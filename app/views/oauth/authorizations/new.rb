# frozen_string_literal: true

module Views
  # The consent screen: who is asking, where the browser goes next, which account and what it may
  # do. The client chooses its own name, so the redirect's origin is shown beside it as the part
  # that cannot be made up.
  class Oauth::Authorizations::New < Application
    prop :authorization, _Any
    prop :payload, String

    def page_title = "Allow #{@authorization.client_name}?"

    def view_template
      h1 { "Allow #{@authorization.client_name} to use your Codaset account?" }

      dl(class: :@facts) do
        dt { 'Returns you to' }
        dd { code(data: { redirect_origin: true }) { redirect_origin } }
        dt { 'Account' }
        dd(data: { account: true }) { masked_email }
      end

      h2 { 'It is asking to' }
      ul(class: :@permissions) do
        scopes.each do |scope|
          li(data: { scope: }) { Oauth::Scopes.describe(scope) }
        end
      end

      p(class: :@hint) do
        'Only allow apps you trust. You can disconnect an app at any time from connected apps.'
      end

      render_form

      p(class: :@manage) do
        a(href: view_context.oauth_connections_path) { 'Manage connected apps' }
      end
    end

    private

      def scopes = @authorization.scopes

      # Deny comes first, so Enter in the form does not approve anything.
      def render_form
        form(action: view_context.oauth_authorization_path, method: 'post', class: :@form) do
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'payload', value: @payload)

          render_read_only if read_only_choice?

          p(class: :@actions) do
            button(type: 'submit', name: 'decision', value: 'deny', data: { variant: 'quiet' }) do
              'Deny'
            end
            button(type: 'submit', name: 'decision', value: 'approve') { 'Allow' }
          end
        end
      end

      def read_only_choice? = scopes.include?('read') && scopes.size > 1

      def render_read_only
        label(class: :@read_only) do
          input(type: 'checkbox', name: 'read_only', value: '1',
                aria: { describedby: 'read-only-hint' })
          plain ' Allow read access only'
        end
        p(id: 'read-only-hint', class: :@hint) do
          'The app can then see your work but not create or change anything.'
        end
      end

      # Only the origin: the path and query are the client's business, and a long URL would bury
      # the host, which is what the user needs to recognise.
      def redirect_origin
        uri = URI.parse(@authorization.redirect_uri)
        return @authorization.redirect_uri if !uri.scheme || !uri.host

        port = uri.port == uri.default_port ? '' : ":#{uri.port}"
        "#{uri.scheme}://#{uri.host}#{port}"
      rescue URI::InvalidURIError
        @authorization.redirect_uri
      end

      # Masked as in the account menu, so the address is recognisable without being on show to
      # anybody looking over a shoulder.
      def masked_email
        local, _sep, domain = Current.user.email_address.partition('@')
        keep = local.length > 4 ? 2 : 1
        "#{local[0, keep]}#{'•' * 3}@#{domain}"
      end
  end
end
