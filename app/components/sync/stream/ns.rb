# frozen_string_literal: true

module Components
  # The declarative contract between a server-rendered region and the sync runtime.
  #
  #   <sync-stream subscription='{"channel":"Sync::BoardChannel"}'
  #                heads='{"cards:org:abc":"1757000000000-0"}'>
  #     …normal server-rendered markup…
  #   </sync-stream>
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
  # The client adds `sync_fragment=1` to the current URL by default. Supply `url` when a GET
  # at that location would render a different page, as after an unsuccessful form submission.
  #
  # `release` names the build that rendered the markup. A page outlives a deploy, and the next
  # build's markup needs its own stylesheets and scripts, which a morph does not bring: every CSS
  # module class is named after its file's absolute path, and each release is a new directory. So a
  # fragment from another release is never morphed in; the client reloads the page instead.
  #
  # A morph replaces this element's *children*, never the element, so the socket and sequencer
  # driving the morph survive it — enforced structurally by `morphStyle: 'innerHTML'` in
  # app/components/sync/runtime/morph.js.
  class Sync::Stream < Application
    register_element :sync_stream

    prop :subscription, Hash
    prop :heads, Hash, default: -> { {} }
    prop :url, _Nilable(String), default: nil

    # The directory names the classes and the manifest the files, so between them they change
    # whenever a page's assets would. A digest, because a path is nobody else's business.
    def self.release
      @release ||= begin
        manifest = Proscenium.config.manifest_path
        Digest::SHA256.hexdigest("#{Rails.root}\n#{manifest.read if manifest.exist?}")[..11]
      end
    end

    def view_template(&)
      sync_stream(subscription: @subscription.to_json, heads: @heads.to_json, url: @url,
                  release: self.class.release) do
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

        p(id: 'sync-status-gone', class: %i[@status @gone], role: 'alert') do
          span(class: :@dot)
          plain 'This page was deleted or you no longer have access.'
        end

        # Only for a page holding something unsent, which would otherwise have been reloaded.
        div(id: 'sync-status-outdated', class: %i[@status @outdated], role: 'status') do
          span(class: :@dot)
          span { 'Codaset has been updated. Finish what you’re writing, then reload the page.' }
          button(type: 'button', data: { variant: 'quiet' }) { 'Reload' }
        end
      end
  end
end
