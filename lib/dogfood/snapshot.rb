# frozen_string_literal: true

require 'tmpdir'

module Dogfood
  # One invocation owns one set of exports. Reset can load the same checked inputs again
  # inside its replacement transaction without another network read.
  class Snapshot
    class Invalid < StandardError; end

    attr_reader :stage

    REPOSITORIES = %w[workroom niptuck codaset proscenium proscenium-ui posthouse
                      posthouse-ops].freeze

    def initialize(output: $stdout)
      @output = output
    end

    def validate!
      @started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      progress 'Checking configuration',
               remedy: 'the seven GitHub repositories and two Shortcut workflows'
      @sources = Seeds::Exporters.snapshot_sources
      check_sources!
      progress 'Checking operator', remedy: 'DOGFOOD_OPERATOR_EMAIL, PRIVATE_ACCESS_EMAILS, ' \
                                            'DOGFOOD_GITHUB_LOGIN and DOGFOOD_SHORTCUT_MEMBER_ID'
      @email = ENV.fetch('DOGFOOD_OPERATOR_EMAIL')
      @identities = { github_login: ENV.fetch('DOGFOOD_GITHUB_LOGIN'),
                      shortcut_member_id: ENV.fetch('DOGFOOD_SHORTCUT_MEMBER_ID') }
      Seeds::Source::People.new(operator: User.new(email_address: @email), **@identities)
      progress 'Checking provider credentials',
               remedy: 'DOGFOOD_GITHUB_TOKEN and SHORTCUT_API_TOKEN'
      raise Invalid if ENV['DOGFOOD_GITHUB_TOKEN'].blank? || ENV['SHORTCUT_API_TOKEN'].blank?

      @exports = fetch
      progress 'Checking loadability'
      Rehearsal.run { load!(stage: 'Checking loadability') }
      @verification.report(@output)
      progress "Verified #{@exports.size} sources; current dataset retained"
      self
    rescue Seeds::Source::Links::Invalid => e
      raise Invalid, "#{@stage} failed (elapsed #{elapsed}s); current dataset retained. " \
                     "#{e.message}. Check them on GitHub and rerun.", cause: nil
    rescue StandardError
      # Provider, JSON and database exceptions may contain private records or credentials.
      raise Invalid, "#{@stage} failed (elapsed #{elapsed}s); current dataset retained. " \
                     "Check #{@remedy} and rerun.", cause: nil
    end

    def load!(stage: 'Loading')
      raise Invalid if !@exports || !ApplicationRecord.current_transaction.open?

      Rails.logger.silence(Logger::UNKNOWN) do
        progress "#{stage}: templates and operator"
        Workflow::Template.sync!
        operator = User.create!(email_address: @email)
        people = Seeds::Source::People.new(operator:, **@identities)
        dataset = Seeds::Source.import!(@exports, operator:, people:, sources: @sources) do |key|
          progress "#{stage}: #{key}", remedy: 'mappings, comments and source identities'
        end
        progress 'Verifying imported records', remedy: 'source counts, discussions and destinations'
        @verification = Verification.new(@exports)
        @verification.check!(dataset)
        dataset
      end
    end

    private

      def elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - @started).round(2)

      def check_sources!
        expected = REPOSITORIES + %w[harley_therapy_engineering harley_therapy_everyone]
        raise Invalid if @sources.keys.sort != expected.sort

        @sources.each do |key, config|
          if REPOSITORIES.include?(key)
            raise Invalid if config.values_at('provider', 'repo') != ['github', "joelmoss/#{key}"]
          else
            name = key.delete_prefix('harley_therapy_').capitalize
            fields = config.values_at('provider', 'workspace', 'shortcut_workflow')
            raise Invalid if fields != ['shortcut', 'harleytherapy', name]
          end
        end
      end

      def progress(message, remedy: 'operator configuration, mappings and database constraints')
        @stage = message
        @remedy = remedy
        @output.puts "#{message} (elapsed #{elapsed}s)"
        @output.flush
      end

      def fetch
        Dir.mktmpdir('dogfood-') do |dir|
          paths = @sources.keys.index_with { Pathname(dir).join("#{it}.json") }
          @sources.each do |key, config|
            next if config.fetch('provider') != 'github'

            progress "Fetching GitHub #{key}", remedy: 'credentials, Issues access and pagination'
            paths.fetch(key).write(JSON.generate(github(config)), mode: 'wx')
          end
          progress 'Fetching Shortcut workflows',
                   remedy: 'credentials, totals and missing or duplicate stories/comments'
          Seeds::Exporters::Shortcut.snapshot(sources: @sources).each do |key, data|
            paths.fetch(key).write(JSON.generate(data), mode: 'wx')
          end
          progress 'Reading fresh exports', remedy: 'temporary storage and all nine export files'
          paths.transform_values { JSON.parse(it.read) }
        end
      end

      def github(config)
        token = ENV.fetch('DOGFOOD_GITHUB_TOKEN')
        attempts = 0
        begin
          attempts += 1
          Seeds::Exporters::Github.new(config, token:).export
        rescue Seeds::Exporters::Github::TransientError
          @remedy = 'GitHub availability and rate limits'
          raise if attempts >= 3

          wait = 2**(attempts - 1)
          warn "#{@stage}: retry #{attempts}; waiting #{wait}s"
          sleep wait
          retry
        end
      end
  end
end
