# frozen_string_literal: true

require 'active_support'
require 'active_support/core_ext/enumerable'
require 'active_support/core_ext/string/inflections'

# The files changed since the last commit, and the tests most likely to notice. A guess, made to be
# quick and to err towards more tests: `bin/check` with no options is what proves a change.
class ChangedFiles
  # Above this many test files the whole suite, which has every core to itself, is as quick.
  MOST_FILES = 12

  # Can affect any Rails test.
  EVERYTHING = %r{\A(config/|db/(?!seeds)|Gemfile|\.ruby-version|app/[^/]+/application\w*\.rb|
                     test/(test_helper|fixtures/|test_helpers/))}x

  # Can affect any JS test.
  ALL_JS = %r{\A(package\.json|bun\.lock|bunfig\.toml|bun-setup\.js|\.bun-version|
               test/proscenium\.preload\.js)}x

  # Screens whose system tests are not named after them.
  SYSTEM_TESTS = { 'home' => 'dashboard', 'kanban' => 'multiplayer',
                   'sync' => 'multiplayer' }.freeze

  # Every changed file, or only those among the given files and directories.
  def initialize(paths = [])
    diff = %w[git diff --name-only --no-renames]
    @present = lines(*diff, '--diff-filter=d', 'HEAD', '--', *paths) |
               lines(*%w[git ls-files --others --exclude-standard --], *paths)
    @all = @present + lines(*diff, '--diff-filter=D', 'HEAD', '--', *paths)
  end

  def none? = @all.empty?

  def ruby
    @present.select { it.match?(/\.(rb|rake)\z|\AGemfile\z/) || ruby_script?(it) }
  end

  # Test files, or `:all`.
  def rails_tests
    return :all if @all.grep(EVERYTHING).any?

    found = @all.grep(%r{\A(app|lib|db/seeds)\b.*\.rb\z}).map { tests_of(it) }
    return :all if found.any?(&:empty?)

    tests = found.flatten | @present.grep(%r{\Atest/(?!system/).*_test\.rb\z})
    tests |= Dir['test/lint/*_test.rb'] if @all.grep(%r{\A(app|lib)/}).any?
    tests.size > MOST_FILES ? :all : tests
  end

  # Test files, or `:all`.
  def js_tests
    return :all if @all.grep(ALL_JS).any?

    affected = @all.grep(/\.js\z/)
    # Grows as it goes, to reach what imports the importers.
    affected.each { |file| affected.concat(importers_of(file) - affected) }
    affected.select { it.end_with?('.test.js') && File.exist?(it) }
  end

  def system_tests
    names = @all.grep(%r{\Aapp/(views|components)/}).flat_map { screens(it) }.uniq
    names |= SYSTEM_TESTS.values_at(*names).compact
    system_files.select do |test|
      @present.include?(test) ||
        names.any? { |name| File.basename(test).match?(/(\A|_)#{Regexp.escape(name)}s?_/) }
    end
  end

  private

    def lines(*command) = IO.popen(command, &:readlines).map(&:chomp)

    def ruby_script?(file)
      File.extname(file).empty? && File.file?(file) &&
        File.open(file) { it.gets.to_s.match?(/\A#!.*\bruby\b/) }
    end

    # Tests in the place that matches the source's, and any that name its class.
    def tests_of(source)
      path = source.delete_suffix('.rb').sub(%r{\A(app/|lib/(?=rubocop/)|db/(?=seeds/))}, '')
      path = "lib/#{path}" if path.start_with?('seeds/')
      places = [path]
      places << "controllers/#{path[%r{\Aviews/(.+)/}, 1]}_controller" if path.start_with?('views/')
      placed = places.flat_map { Dir["test/#{it}_test.rb", "test/#{it}/**/*_test.rb"] }

      placed | tests_naming(path.sub(%r{\A[^/]+/(concerns/)?}, '').camelize)
    end

    def tests_naming(constant)
      pattern = /(?<!\w)#{Regexp.escape(constant)}\b/
      test_sources.filter_map { |file, text| file if text.match?(pattern) }
    end

    # The directories a view or component is in, which system tests are named after.
    def screens(file)
      *directories, name = file.split('/').drop(2)
      directories = [name[/\A\w+/]] if directories.empty?
      directories.map(&:singularize)
    end

    def importers_of(file)
      js_sources.filter_map { |importer, text| importer if text.include?("'/#{file}'") }
    end

    def system_files = @system_files ||= Dir['test/system/**/*_test.rb']

    def test_sources
      @test_sources ||= (Dir['test/**/*_test.rb'] - system_files).index_with { File.read(it) }
    end

    def js_sources
      @js_sources ||= lines(*%w[git ls-files --cached --others --exclude-standard *.js])
                      .select { File.file?(it) }.index_with { File.read(it) }
    end
end
