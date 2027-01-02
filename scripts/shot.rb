# frozen_string_literal: true

# Saves screenshots of pages as a signed-in user would see them. Run it with `bin/dev shot`. It
# serves the app itself, from the development database, so nothing else need be running.

require 'optparse'
require 'playwright'
require 'puma'
require 'puma/server'

class Shot
  HEIGHTS = { 320 => 568, 375 => 812, 768 => 1024 }.freeze
  DEFAULT_USER = 'margaret.hamilton@codaset.app'

  def initialize(argv)
    @widths = [320, 768, 1440]
    @out = 'tmp/shots'
    @paths = parser.parse(argv)
    abort parser.help if @paths.empty?
  end

  # Returns whether every page loaded without an error.
  def run
    session = sign_in if !@signed_out
    FileUtils.mkdir_p(@out)

    serve do |origin|
      Playwright.create(playwright_cli_executable_path: 'node_modules/.bin/playwright') do |driver|
        driver.chromium.launch(headless: true) do |browser|
          @paths.product(@widths).map { |path, width| shoot(browser, origin, path, width, session) }
                .all?
        end
      end
    end
  ensure
    # Not `destroy`, which would reach for the sockets of a browser that has gone.
    session&.delete
  end

  private

    def parser
      @parser ||= OptionParser.new do |opts|
        opts.banner = 'Usage: bin/dev shot PATH... [options]'
        opts.on('--widths 320,768', Array, 'Viewport widths (320,768,1440)') do |widths|
          @widths = widths.map { Integer(it) }
        end
        opts.on('--as EMAIL', "Who to sign in as (#{DEFAULT_USER})") { @email = it }
        opts.on('--signed-out', 'Visit as somebody signed out') { @signed_out = true }
        opts.on('--dark', 'Prefer the dark colour scheme') { @dark = true }
        opts.on('--full', 'The whole page, not only what fits the viewport') { @full = true }
        opts.on('--out DIR', 'Where to save (tmp/shots)') { @out = it }
      end
    end

    def sign_in
      email = @email || DEFAULT_USER
      user = User.find_by(email_address: email)
      if !user
        known = User.order(:email_address).limit(10).pluck(:email_address)
        abort "No user #{email}. Pass --as with one of: #{known.join(', ')}"
      end

      user.sessions.create!(user_agent: 'bin/dev shot', ip_address: '127.0.0.1')
    end

    def serve
      server = Puma::Server.new(Rails.application, nil, min_threads: 1, max_threads: 5,
                                                        log_writer: Puma::LogWriter.null)
      port = server.add_tcp_listener('127.0.0.1', 0).addr[1]
      server.run
      yield "http://localhost:#{port}"
    ensure
      server&.stop(true)
    end

    def shoot(browser, origin, path, width, session)
      context = browser.new_context(
        viewport: { width:, height: HEIGHTS.fetch(width, 900) },
        colorScheme: @dark ? 'dark' : 'light', reducedMotion: 'reduce'
      )
      context.add_cookies([cookie(session, origin)]) if session
      page = context.new_page
      errors = []
      page.on('pageerror', ->(error) { errors << error.message })

      response = page.goto("#{origin}#{path}")
      settle(page)
      file = "#{@out}/#{name(path, width)}.png"
      page.screenshot(path: file, fullPage: @full || false, animations: 'disabled')
      report(file, page, response, origin + path, errors)
    ensure
      context&.close
    end

    # A page that keeps fetching is still worth a picture.
    def settle(page)
      page.wait_for_load_state(state: 'networkidle', timeout: 5_000)
    rescue Playwright::TimeoutError
      nil
    end

    def report(file, page, response, asked, errors)
      puts "#{file}  #{response.status}"
      puts "  ended at #{page.url}" if page.url != asked
      puts '  scrolls sideways' if page.evaluate(
        'document.documentElement.scrollWidth > document.documentElement.clientWidth'
      )
      errors.each { puts "  JavaScript error: #{it}" }
      response.ok && errors.empty?
    end

    def name(path, width)
      page = path.parameterize.presence || 'home'
      [page, width, ('dark' if @dark)].compact.join('-')
    end

    # Signed as Authentication#start_new_session_for signs it.
    def cookie(session, origin)
      env = Rails.application.env_config.merge(Rack::MockRequest.env_for(origin))
      jar = ActionDispatch::Request.new(env).cookie_jar
      jar.signed[:session_id] = session.id
      { name: 'session_id', value: Rack::Utils.escape(jar[:session_id]), url: origin }
    end
end

abort 'Only in development or test: it signs in as anybody.' if !Rails.env.local?
exit Shot.new(ARGV).run
