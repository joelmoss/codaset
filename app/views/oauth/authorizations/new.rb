# frozen_string_literal: true

module Views
  # The client chooses its own name. Show where the browser will return before asking for access.
  class Oauth::Authorizations::New < Application
    prop :authorization, _Any
    prop :payload, String

    def page_title = "Connect #{@authorization.client_name}? · Codaset"

    def view_template
      div(class: :@consent) do
        h1 do
          plain 'Connect '
          bdi { @authorization.client_name }
          plain '?'
        end
        dl(class: :@identity) do
          dt { 'Codaset account' }
          dd(data: { account: true }) { Current.user.masked_email }
          dt { 'Return to' }
          dd do
            code(data: { redirect_origin: true }) do
              ::Oauth.callback_origin(@authorization.redirect_uri)
            end
          end
        end

        render_form

        p(class: :@hint) do
          plain 'Only connect apps you trust. Revoke access in '
          a(href: view_context.oauth_connections_path) { 'Connected apps' }
          plain '.'
        end
      end
    end

    private

      def render_form
        form(action: view_context.oauth_authorization_path, method: 'post') do
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'payload', value: @payload)

          if @authorization.scopes.one?
            h2 { 'Read only' }
            p(data: { scope: 'read' }) { Oauth::Scopes.describe('read') }
          else
            fieldset do
              legend { 'Choose access' }
              render_option('read', ['read'])
              render_option('requested', @authorization.scopes)
            end
          end

          # Deny first so an implicit submission never grants access.
          div(class: :@actions) do
            button(type: 'submit', name: 'decision', value: 'deny', data: { variant: 'quiet' }) do
              'Deny'
            end
            button(type: 'submit', name: 'decision', value: 'approve') { 'Allow access' }
          end
        end
      end

      def render_option(value, scopes)
        read = value == 'read'
        label(class: :@option) do
          input(type: 'radio', name: 'access', value:, checked: read,
                aria: { labelledby: "#{value}-label", describedby: "#{value}-details" })
          span do
            strong(id: "#{value}-label") { Oauth::Scopes.label(scopes) }
            span(id: "#{value}-details", class: :@description) do
              scopes.each do |scope|
                next if !read && scope == 'read'

                span(data: { scope: }) { Oauth::Scopes.describe(scope) }
                whitespace
              end
            end
          end
        end
      end
  end
end
