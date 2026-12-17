# frozen_string_literal: true

module Sync
  module Store
    # Redis-backed store. Used in development and production.
    #
    # **Nothing here is allowed to fail a request.** Publishing happens after the Postgres commit,
    # so an exception escaping this class would report failure on a write that already succeeded —
    # the board would snap a card back to a column the database no longer agrees with. Head reads
    # sit in a before_action on every synced page, so an exception there would turn a cache outage
    # into a site outage. Both degrade instead: the app falls back to exactly the working
    # server-rendered app it was before sync existed.
    #
    # Failures are reported through Rails.error, so they are loud to operators and silent to users.
    #
    # A failure also opens a short circuit. Without it, every request during an outage would pay
    # the full connect timeout, turning "no live updates" into "every page is slow".
    class Redis
      CIRCUIT_OPEN_FOR = 5.seconds

      # REDIS_URL is exported by bin/dev and is the single address every Redis consumer shares —
      # Action Cable, Sidekiq and this. The fallback matches cable.yml so an unset variable still
      # lands everything in the same place rather than splitting them across databases.
      # `namespace` prefixes every key. Empty in the app — one Rails environment owns its Redis
      # database. The suite passes a per-process value, because `clear!` deletes by wildcard and
      # tests run in parallel forks against one shared Redis: without it, one worker's setup
      # wipes another worker's stream mid-assertion, and which test fails changes run to run.
      def initialize(url: ENV.fetch('REDIS_URL', 'redis://localhost:6379/0'), pool_size: nil,
                     namespace: '')
        timeout = Rails.application.config.x.sync.redis_timeout || 0.5
        size = pool_size || ENV.fetch('RAILS_MAX_THREADS', 5).to_i
        @namespace = namespace
        @pool = ConnectionPool.new(size:, timeout:) do
          ::Redis.new(url:, timeout:, reconnect_attempts: 0)
        end
        @mutex = Mutex.new
        @failed_until = nil
      end

      def available?
        @mutex.synchronize { @failed_until.nil? || Time.current >= @failed_until }
      end

      # One pipelined round trip regardless of how many streams a write fans out to. A card that
      # changes organisation touches up to four streams, and issuing those serially would put four
      # round trips of latency inside every drag.
      def append(entries, maxlen: 1000)
        return {} if entries.blank?
        return {} if !available?

        names = entries.keys
        ids = with_redis([]) do |redis|
          redis.pipelined do |pipe|
            entries.each do |name, payload|
              pipe.xadd(key(name), fields(payload), maxlen:, approximate: true)
            end
          end
        end
        return {} if ids.blank?

        names.zip(ids).to_h
      end

      def head(names)
        wanted = Array(names)
        return {} if wanted.empty?
        return wanted.index_with { nil } if !available?

        rows = with_redis([]) do |redis|
          redis.pipelined do |pipe|
            wanted.each do |name|
              pipe.xrevrange(key(name), '+', '-', count: 1)
            end
          end
        end
        return wanted.index_with { nil } if rows.blank?

        wanted.zip(rows).to_h { |name, row| [name, row&.first&.first] }
      end

      # --- Expiring sets (field locks) ---------------------------------------------------------
      #
      # These three check the circuit like `append` and `head` do. This is the lock path, driven
      # by a claim on every focus and a refresh every ten seconds for as long as somebody sits in
      # a field — so it runs on a timer nothing else here does, and without the check it was the
      # only traffic that would not back off during an outage, re-reporting to
      # `Rails.error` on each attempt. The breaker existing to damp an outage while the busiest
      # caller ignored it is the wrong way round.

      # One round trip: record the member and push the key's own expiry out. The key TTL is what
      # collects a room after its last occupant leaves — there is nobody left to sweep it, and a
      # sorted set with no members still costs a key.
      def mark(key, member, at: Time.current, ttl: 60)
        return nil if !available?

        with_redis(nil) do |redis|
          redis.pipelined do |pipe|
            pipe.zadd(member_key(key), at.to_f, member)
            pipe.expire(member_key(key), ttl.to_i)
          end
        end
        nil
      end

      # Stale members are dropped on read rather than swept on a timer. There is no reliable
      # moment to sweep — the process that would do it may be the one that died — and a read is
      # exactly when staleness starts to matter.
      def members(key, since: nil)
        return [] if !available?

        floor = since ? since.to_f : '-inf'
        with_redis([]) do |redis|
          redis.zremrangebyscore(member_key(key), '-inf', "(#{floor}") if since
          redis.zrangebyscore(member_key(key), floor, '+inf')
        end
      end

      def forget(key, member)
        return nil if !available?

        with_redis(nil) { |redis| redis.zrem(member_key(key), member) }
        nil
      end

      # The one method that raises. Only an operator clears the store, after a dataset reset,
      # and old heads and field locks must not silently outlive their IDs. Tries even with the
      # circuit open, and leaves reporting to the caller.
      def clear!
        @pool.with do |redis|
          keys = redis.keys(key('*')) + redis.keys(member_key('*'))
          redis.del(*keys) if keys.any?
        end
        nil
      rescue ::Redis::BaseError, ::ConnectionPool::TimeoutError, SocketError, IOError
        trip_circuit
        raise
      end

      private

        def key(name) = "sync:stream:#{@namespace}#{name}"
        def member_key(name) = "sync:set:#{@namespace}#{name}"

        # Redis stream entries are field/value pairs. The payload is small and opaque to the
        # client, which only ever reads the id — it is here so the deferred DOM-ops path has
        # something to replay.
        def fields(payload) = { 'p' => payload.to_json }

        def with_redis(fallback, &)
          @pool.with(&)
        rescue ::Redis::BaseError, ::ConnectionPool::TimeoutError, SocketError, IOError => e
          trip_circuit
          Rails.error.report(e, handled: true, source: 'sync.store.redis')
          fallback
        end

        def trip_circuit
          @mutex.synchronize { @failed_until = Time.current + CIRCUIT_OPEN_FOR }
        end
    end
  end
end
