# frozen_string_literal: true

require 'fileutils'

# One full test suite at a time on this machine, whichever checkout it is in: each already uses
# every core, and two in one checkout would share its test databases.
#
# The kernel drops the lock when the process holding it ends, however it ends, so it is never stale.
# Ruby closes the file in anything that process starts, so a browser left behind can't keep it.
module SuiteLock
  PATH = File.expand_path('~/.cache/full-test-suite.lock')

  # Tells a suite started by bin/check that its parent already holds the lock.
  HELD = 'SUITE_LOCK_HELD'

  module_function

  def hold(path = PATH, &)
    return forwarding_signals(&) if ENV[HELD]

    FileUtils.mkdir_p File.dirname(path)
    File.open(path, File::RDWR | File::CREAT) do |file|
      if !file.flock(File::LOCK_EX | File::LOCK_NB)
        warn "Waiting for another test suite to finish: #{file.read.strip}"
        file.flock(File::LOCK_EX)
      end
      file.truncate(0)
      file.rewind
      file.write "pid #{Process.pid} in #{Dir.pwd}"
      file.flush

      ENV[HELD] = '1'
      begin
        forwarding_signals(&)
      ensure
        ENV.delete(HELD)
      end
    end
  end

  # Runs a command to its end, inside `hold`, and returns its exit status.
  def run(*command)
    pid = spawn(*command)
    running << pid
    _, status = Process.wait2(pid)
    status.exitstatus || (128 + status.termsig)
  ensure
    running.delete(pid)
  end

  def running = @running ||= []

  # Ends with its commands rather than before them, so the lock outlasts the tests it is for. An
  # interrupt from the terminal reaches them by itself.
  def forwarding_signals
    interrupt = trap('INT') { nil }
    term = trap('TERM') { running.each { Process.kill('TERM', it) } }
    yield
  ensure
    trap('INT', interrupt)
    trap('TERM', term)
  end
end
