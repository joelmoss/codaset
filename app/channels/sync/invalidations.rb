# frozen_string_literal: true

module Sync
  module Invalidations
    private

      def stream_invalidations(names)
        # A membership can end while its subscription is still open. Send only the invalidation,
        # never a card or actor id, even in the gap before the viewer's fragment resubscribes.
        names.each do |name|
          stream_from name, coder: ActiveSupport::JSON do |signal|
            transmit signal.slice('stream', 'head')
          end
        end

        # Catch up on any changes missed while disconnected.
        transmit({ type: 'heads', heads: Stream.head(names) })
      end
  end
end
