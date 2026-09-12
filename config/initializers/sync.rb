# frozen_string_literal: true

# Sync keeps everything ephemeral in Redis: stream head ids now, presence and field locks later.
# Nothing here is authoritative — Postgres is. Lose the lot and clients re-fetch.
#
# Redis in development as well as production, deliberately. `bin/dev` already starts the container
# and exports REDIS_URL (see DOCKER_SERVICES in .env.local), and `bin/jobs` runs Sidekiq in a
# *separate process*, so an in-memory store would silently swallow any signal raised outside the
# web process. Dev/prod parity matters more than zero-setup here, because the bugs this feature
# exists to prevent are exactly the ones that only show up across processes.
#
# Test uses the memory adapter: deterministic, no external process, and safe under the suite's
# parallel workers.
Rails.application.configure do
  # NB: `adapter`, not `store`. config.x.* is an ActiveSupport::OrderedOptions, which inherits
  # from Hash, so `.store` resolves to Hash#store(key, value) and raises ArgumentError rather than
  # reading the key you meant.
  config.x.sync.adapter = Rails.env.test? ? :memory : :redis

  # Retention per stream. The refetch is the replay, so v1 only ever reads the head id and one
  # entry would do — but a thousand costs a few megabytes and keeps real Last-Event-ID replay and
  # the deferred DOM-ops path buildable without changing storage semantics under live clients.
  config.x.sync.stream_maxlen = 1000

  # Short, because a sync call sits inline in the request. Blowing this budget degrades to "no
  # live updates", never to a failed write.
  config.x.sync.redis_timeout = 0.5
end
