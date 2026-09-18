# frozen_string_literal: true

module Components
  # The declarative contract between a server-rendered region and the sync runtime.
  #
  #   <sync-stream subscription='{"channel":"Sync::BoardChannel"}'
  #                heads='{"cards:org:abc":"1757000000000-0"}'>
  #     …normal server-rendered markup…
  #   </sync-stream>
  #
  # Two attributes, both JSON, both plural.
  #
  # `subscription` is the Action Cable params hash, passed through verbatim. The channel decides
  # what the client may listen to — `Sync::BoardChannel` takes no stream names at all and derives
  # them from the session — so nothing here is a capability and nothing needs signing.
  #
  # `heads` is the map of stream name to the id the markup inside was rendered from. Plural because
  # a viewer in two organisations depends on three org streams — those two plus their own
  # personal one — and a
  # single-head element would leave them watching one and silently blind to the others.
  #
  # The refetch URL is not an attribute. The client derives it from `location` plus
  # `sync_fragment=1`, so the same action, with the same query string, re-renders exactly what is
  # on screen. See ControllerConcerns::SyncFragment#sync_fragment?.
  #
  # A morph replaces this element's *children*, never the element, so the socket and sequencer
  # driving the morph survive it — enforced structurally by `morphStyle: 'innerHTML'` in
  # app/components/sync/runtime/morph.js.
  class Sync::Stream < Application
    register_element :sync_stream

    prop :subscription, Hash
    prop :heads, Hash, default: -> { {} }

    def view_template(&)
      sync_stream(subscription: @subscription.to_json, heads: @heads.to_json) do
        render_status
        yield
      end
    end

    private

      # Both banners are rendered up front and switched by CSS off `data-sync-status`, so the
      # element never has to build DOM to report a problem — which matters most exactly when it is
      # least able to.
      #
      # ## Why the server writes the last-synced time, and JS never touches it
      #
      # The obvious version had the element stamp the time on connect and after every morph. The
      # first half does not work: a custom element upgraded while the parser is still inside it
      # runs `connectedCallback` with **no children yet**, so the lookup finds nothing and the
      # banner stays blank — silently, and only in the case that matters. Measured under happy-dom
      # and true of the parsing path in a real browser too.
      #
      # The second half turns out to be unnecessary. This banner is re-rendered in every fragment,
      # so a successful morph brings a fresh timestamp with it for free — and while the connection
      # is down no fragment arrives, which is exactly when the value must stop moving. "Last
      # updated" maintains itself, with no clock, no timer and no JS.
      #
      # Consequently they are NOT `data-sync-preserve`: being replaced by the morph is the point.
      #
      # UTC, spelled out. The app does nothing with time zones anywhere else, and an unlabelled
      # wall-clock time from a server in another zone is worse than an honest one.
      def render_status
        now = Time.current.utc

        p(id: 'sync-status-offline', class: %i[@status @offline]) do
          span(class: :@dot)
          plain 'Not live — reconnecting. Last updated '
          time(class: :@when, datetime: now.iso8601) { now.strftime('%H:%M UTC') }
          plain '.'
        end

        p(id: 'sync-status-gone', class: %i[@status @gone]) do
          span(class: :@dot)
          plain 'This has been deleted. What you see below is no longer live.'
        end
      end
  end
end
