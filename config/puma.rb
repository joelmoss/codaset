# frozen_string_literal: true

# This configuration file will be evaluated by Puma. The top-level methods that
# are invoked here are part of Puma's configuration DSL. For more information
# about methods provided by the DSL, see https://puma.io/puma/Puma/DSL.html.
#
# Puma starts a configurable number of processes (workers) and each process
# serves each request in a thread from an internal thread pool.
#
# You can control the number of workers using ENV["WEB_CONCURRENCY"]. You
# should only set this value when you want to run 2 or more workers. The
# default is already 1. You can set it to `auto` to automatically start a worker
# for each available processor.
#
# The ideal number of threads per worker depends both on how much time the
# application spends waiting for IO operations and on how much you wish to
# prioritize throughput over latency.
#
# As a rule of thumb, increasing the number of threads will increase how much
# traffic a given process can handle (throughput), but due to CRuby's
# Global VM Lock (GVL) it has diminishing returns and will degrade the
# response time (latency) of the application.
#
# The default is set to 3 threads as it's deemed a decent compromise between
# throughput and latency for the average Rails application.
#
# Any libraries that use a connection pool or another resource pool should
# be configured to provide at least as many connections as the number of
# threads. This includes Active Record's `pool` parameter in `database.yml`.
threads_count = ENV.fetch('RAILS_MAX_THREADS', 3)
threads threads_count, threads_count

# Specifies the `port` that Puma will listen on to receive requests; default is 3000.
port ENV.fetch('PORT', 3000)

# Allow puma to be restarted by `bin/rails restart` command.
plugin :tmp_restart

# Specify the PID file. Defaults to tmp/pids/server.pid in development.
# In other environments, only set the PID file if requested.
pidfile ENV['PIDFILE'] if ENV['PIDFILE']

if ENV['RAILS_CADDY_DEV'] && (ENV['RAILS_ENV'] == 'development' || ENV['RAILS_ENV'].nil?)
  after_booted do
    Rails.logger.debug do
      "\n✅ Now running at #{"https://#{ENV['RAILS_CADDY_DEV_DOMAIN']}.localhost"}\n" # rubocop:disable Style/FetchEnvVar
    end
  end
end

# Run Sidekiq inside Puma in development, so `bin/dev` is the only process you need.
#
# Development used ActiveJob's :async adapter before this, which meant jobs ran on an in-process
# thread pool and Sidekiq — the adapter production actually uses — was never exercised locally.
# Embedding it gives dev/production parity for the queue without a second terminal.
#
# Only in single mode: under `WEB_CONCURRENCY > 1` this hook runs in the Puma master, which serves
# no requests, and each forked worker would otherwise want its own copy. Production runs a real
# worker via bin/jobs, which is what you want when jobs and requests should scale separately.
if ENV.fetch('RAILS_ENV', 'development') == 'development' &&
   ENV.fetch('WEB_CONCURRENCY', '1').to_i <= 1
  require 'sidekiq'
  require 'sidekiq/embedded'

  embedded_sidekiq = nil

  after_booted do
    # Built here rather than at file scope: this runs after Rails has booted, so job classes are
    # loadable and REDIS_URL (exported by bin/dev) is in the environment. Sidekiq reads REDIS_URL
    # itself, which is how it lands on the same Redis as Action Cable and Sync::Store.
    sidekiq_config = Sidekiq::Config.new
    sidekiq_config.concurrency = ENV.fetch('SIDEKIQ_CONCURRENCY', 2).to_i
    sidekiq_config.queues = %w[default mailers]
    sidekiq_config.logger = Sidekiq::Logger.new($stdout, level: :info)

    embedded_sidekiq = Sidekiq::Embedded.new(sidekiq_config)
    embedded_sidekiq.run
  end

  after_stopped { embedded_sidekiq&.stop }
end
