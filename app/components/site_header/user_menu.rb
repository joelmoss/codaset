# frozen_string_literal: true

module Components
  class SiteHeader::UserMenu < Proscenium::UI::Dropdown
    include Phlex::Rails::Helpers::FormWith

    prop :user, ::User

    # Gravatar is requested at 2x the rendered size so it stays crisp on retina displays.
    AVATAR_PX = 28
    GRAVATAR_PX = AVATAR_PX * 2

    # Dropdown overrides `source_path` to point every subclass at the gem's base CSS/JS. Point it
    # back at this file so our colocated user_menu.module.css resolves `:@` classes and sideloads;
    # the gem base still loads via the Dropdown ancestor's own source_path in the sideload chain.
    def self.source_path = Pathname.new(__FILE__)

    # A single hashed class on the host element scopes everything — the in-header trigger and the
    # popover-lifted menu body alike (the popover keeps the container in the DOM under the host).
    # See user_menu.module.css.
    def view_template = super(class: :@user_menu)

    private

      def trigger_template
        super { img(src: gravatar_url, alt: 'Account menu', width: AVATAR_PX, height: AVATAR_PX) }
      end

      def body_template
        super do
          ul(role: 'none') do
            li(role: 'none', data_email: true) { obfuscated_email }
            li(role: 'separator', aria_hidden: 'true')
            li(role: 'none') do
              a(href: view_context.oauth_connections_path, role: 'menuitem') { 'Connected apps' }
            end
            li(role: 'none') { sign_out_form }
          end
        end
      end

      # No Turbo in this app, so a sign-out is a real DELETE form. form_with handles the method
      # override and CSRF token for us — matching the delete-form pattern in the
      # ConfirmDelete component.
      def sign_out_form
        form_with(url: view_context.session_path, method: :delete) do |f|
          f.button 'Sign out', role: 'menuitem'
        end
      end

      def gravatar_url
        hash = Digest::MD5.hexdigest(@user.email_address.strip.downcase)
        "https://www.gravatar.com/avatar/#{hash}?s=#{GRAVATAR_PX}&d=identicon"
      end

      # Masks the local part of the address (keeping a leading character or two for recognition)
      # while leaving the domain intact, e.g. `joel@example.com` -> `j•••@example.com`.
      def obfuscated_email
        local, _sep, domain = @user.email_address.partition('@')
        keep = local.length > 4 ? 2 : 1
        "#{local[0, keep]}#{'•' * 3}@#{domain}"
      end
  end
end
