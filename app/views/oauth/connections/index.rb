# frozen_string_literal: true

module Views
  # Every app the user has allowed, one row per grant, with what it may do and a way to
  # disconnect it. Disconnecting is undone by allowing the app again, so it is not confirmed.
  class Oauth::Connections::Index < Application
    prop :grants, _Array(_Any)

    def page_title = 'Connected apps'

    def view_template
      main(class: :@base) do
        h1 { 'Connected apps' }
        p(class: :@hint) do
          'These apps can use your Codaset account. Disconnect one to stop it straight away.'
        end

        if @grants.empty?
          p(data: { empty: true }) do
            'No apps are connected. An app you allow to use your account appears here.'
          end
        else
          ul(class: :@grants) { @grants.each { render_grant(it) } }
        end
      end
    end

    private

      def render_grant(grant)
        li(class: :@grant, data: { grant: grant.id }) do
          div(class: :@details) do
            h2 { grant.client_name }
            ul(class: :@scopes) do
              grant.scopes.each { |scope| li(data: { scope: }) { Oauth::Scopes.describe(scope) } }
            end
            p(class: :@hint) do
              plain 'Connected '
              time(datetime: grant.created_at.iso8601) do
                grant.created_at.to_date.to_fs(:long)
              end
            end
          end
          render_disconnect(grant)
        end
      end

      def render_disconnect(grant)
        form(action: view_context.oauth_connection_path(grant.id), method: 'post') do
          input(type: 'hidden', name: '_method', value: 'delete')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          button(type: 'submit', data: { variant: 'quiet' },
                 aria: { label: "Disconnect #{grant.client_name}" }) { 'Disconnect' }
        end
      end
  end
end
