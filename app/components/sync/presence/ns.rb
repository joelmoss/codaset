# frozen_string_literal: true

module Components
  # Who else is looking at this page, as a stack of initials.
  #
  # Two classes, and the split is forced rather than stylistic.
  #
  # `Presence` is the mount point. It renders in a request, inherits the normal component base, and
  # therefore sideloads its CSS and JS the ordinary way. It renders **empty**: the roster arrives
  # over the wire a moment later, and rendering it server-side would make the page wait on a store
  # read it does not need.
  #
  # `Presence::Stack` is the fragment the channel broadcasts, and it cannot inherit that base.
  # `Proscenium::Phlex::Sideload#before_template` does
  # `(try(:view_context) || try(:helpers)).controller`, which is nil outside a request — so a
  # component built on `Components::Application` raises `NoMethodError` when a channel renders it,
  # not merely odd class names. It is a bare `Phlex::HTML` with CSS modules and an explicit
  # `source_path` pointing at this file, so both classes hash to the same names off the same
  # stylesheet. Verified: the hash is derived from the source path, so an off-request render
  # produces exactly the in-request class names.
  class Sync::Presence < Application
    register_element :sync_presence

    prop :room, String

    def view_template
      sync_presence(class: :@mount, room: @room) { render Stack.new(users: []) }
    end

    # The broadcast fragment. **Must stay viewer-independent**: one render is sent to every
    # subscriber, so anything that would differ per viewer — "you", a permission, a CSRF token —
    # cannot appear here. Marking the viewer is the client's job, off `data-user-id`.
    #
    # This is the only fragment in the whole design that travels as HTML, and viewer-independence
    # is the entire reason it is allowed to. See Sync::PresenceTracking.
    class Stack < Phlex::HTML
      include Proscenium::Phlex::CssModules

      def self.source_path = Rails.root.join('app/components/sync/presence/ns.rb')

      # Buckets, declared in the stylesheet as `.hue_0` … `.hue_11`. Keep in step with it.
      HUES = 12

      def initialize(users:)
        @users = users
        super()
      end

      def view_template
        div(class: :@stack, data: { count: @users.size }) do
          @users.each { |user| render_avatar(user) }
        end
      end

      private

        # Users have no avatar field, so: initials from the email, colour from the id. The colour
        # is hashed rather than assigned, which is what lets the same person be the same colour in
        # every tab and on every server, with no palette to store and nothing to coordinate.
        #
        # The id is deliberately not the source of the initials. These are UUIDv7, so the leading
        # characters are a timestamp — every user created in the same era would show the same two
        # letters, which is the one thing an avatar must never do.
        #
        # ## Why a class and not `style="--presence-hue: 217"`
        #
        # The inline style is the obvious version and it silently does nothing here. This app's CSP
        # sets `style-src 'self' https: 'nonce-…'`, and a nonce does not cover style *attributes* —
        # they need `style-src-attr 'unsafe-inline'`, which would re-open inline styles for the
        # whole application to colour an avatar. Blocked, the custom property never lands, every
        # `oklch(… var(--presence-hue))` is invalid at computed-value time, and the stack renders
        # perfectly except that everyone is transparent. Measured in a browser, not reasoned about.
        #
        # So: a fixed set of buckets, declared in the stylesheet. Twelve distinguishable colours
        # beat three hundred and sixty identical ones anyway.
        def render_avatar(user)
          span(class: [:@avatar, :"@hue_#{hue_for(user.id)}"], title: user.email_address,
               data: { user_id: user.id }) do
            initials_for(user.email_address)
          end
        end

        def hue_for(user_id) = Digest::MD5.hexdigest(user_id.to_s).to_i(16) % HUES

        def initials_for(email)
          local = email.to_s.split('@').first.to_s
          parts = local.split(/[._-]+/).reject(&:empty?)
          return local.first(2).upcase if parts.size < 2

          "#{parts.first[0]}#{parts.last[0]}".upcase
        end
    end
  end
end
