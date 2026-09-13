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
  # a viewer in two organisations depends on two org streams plus their own orphan stream, and a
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
      sync_stream(subscription: @subscription.to_json, heads: @heads.to_json, &)
    end
  end
end
