# frozen_string_literal: true

module Sync
  # Stream ids. Every synced write appends to each stream the record belongs to, and the id the
  # store hands back *is* the version — monotonic per stream, allocated server-side.
  #
  # There is no schema for any of this. Postgres stays authoritative; a stream id only ever answers
  # "is the HTML you are holding still current?", and losing every id costs one redundant refetch
  # per client.
  #
  #   append("cards:org:1" => {...})  => { "cards:org:1" => "1757000000000-0" }
  #   head(%w[cards:org:1])           => { "cards:org:1" => "1757000000000-0" }
  #
  # ## Ordering
  #
  # Ids look like "<milliseconds>-<sequence>". They are NOT ordered by String#<=>, which puts
  # "1757000000000-10" *before* "1757000000000-2" — so a burst of ten writes in one millisecond
  # would silently stop applying after the ninth. Compare with `newer?`, never with `>`.
  #
  # ## Reading a head before the data it describes
  #
  # Always read the head *before* querying the rows you are about to render. A client that holds
  # an id older than its HTML costs one redundant refetch. A client that holds an id *newer* than
  # its HTML believes it is current forever and never refetches again — the one failure in this
  # design with no self-correcting path. ControllerConcerns::SyncFragment enforces the ordering
  # with a prepended before_action so no individual action has to remember it.
  module Stream
    class << self
      # @param entries [Hash{String => Hash}] stream name => opaque payload
      # @return [Hash{String => String}] stream name => new id. Empty when the store is down.
      def append(entries)
        Store.append(entries, maxlen: Rails.application.config.x.sync.stream_maxlen || 1000)
      end

      # @return [Hash{String => String, nil}] nil for a stream nothing has ever written to, and
      #   for every stream when the store is unreachable.
      #
      # Fully qualified deliberately: `delegate` builds its body by string eval, so it has no
      # lexical scope. Inside `class << self` a bare `to: :Store` resolves against the singleton
      # class and raises `uninitialized constant #<Class:Sync::Stream>::Store` at call time.
      delegate :head, to: :'Sync::Store'

      # Is `candidate` strictly newer than `held`?
      #
      # A nil `held` means the client has no id yet, so anything real is newer. A nil `candidate`
      # means the stream is empty or the store is down, which is never newer than something.
      def newer?(candidate, held)
        return false if candidate.nil?
        return true if held.nil?

        (parse(candidate) <=> parse(held)) == 1
      end

      # A head id BELOW the one a client holds means Redis was flushed or restored from an older
      # snapshot. Without noticing, those clients would sit at a high-water mark that the server
      # can never reach again and would never refetch.
      def regressed?(candidate, held)
        return false if candidate.nil? || held.nil?

        (parse(candidate) <=> parse(held)) == -1
      end

      private

        def parse(id)
          ms, seq = id.split('-', 2)
          [ms.to_i, seq.to_i]
        end
    end
  end
end
