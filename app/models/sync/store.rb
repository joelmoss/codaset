# frozen_string_literal: true

module Sync
  # Facade over the ephemeral store that backs sync. Picks an adapter from
  # `config.x.sync.store` and hands every call to it.
  #
  # Two adapters, one contract (see test/models/sync/store_contract.rb, which runs the same
  # assertions against both):
  #
  #   append(entries, maxlen:) => { stream_name => id }   # or {} when the store is unreachable
  #   head(names)              => { stream_name => id }   # missing/unknown streams map to nil
  #   available?               => true/false
  #
  # Ids are Redis stream ids — "<milliseconds>-<sequence>" — and are monotonic *within* a stream.
  # They are opaque to callers: compare them with Sync::Stream.newer?, never with String#<=>,
  # which orders "…-10" before "…-2".
  #
  # **Every method degrades rather than raises.** A store that is down costs live updates and
  # nothing else: writes still commit, pages still render. See Sync::Store::Redis for why.
  module Store
    class << self
      def current
        @current ||= build
      end

      delegate :append, :head, :available?, :clear!, to: :current

      private

        def build
          adapter = Rails.application.config.x.sync.adapter
          case adapter
          when :memory then Memory.new
          when :redis then Redis.new
          else raise ArgumentError, "unknown sync adapter: #{adapter.inspect}"
          end
        end
    end
  end
end
