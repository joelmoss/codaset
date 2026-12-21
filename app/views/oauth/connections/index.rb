# frozen_string_literal: true

module Views
  class Oauth::Connections::Index < Application
    prop :grants, _Array(::Oauth::Grant)

    def page_title = 'Connected apps'

    def view_template
      main(class: :@base) do
        h1 { 'Connected apps' }
        if @grants.empty?
          p(data: { empty: true }) { 'No apps are connected to your account.' }
          render_setup
        else
          p { 'Review what each app can do or disconnect it to stop its access.' }
          ul(class: :@grants) { @grants.each { render_grant(it) } }
          details(class: :@setup) do
            summary { 'Connect another app' }
            render_setup
          end
        end
      end
    end

    private

      def render_setup
        dl(class: :@instructions) do
          dt { 'Codaset CLI' }
          dd do
            plain 'Run '
            code { 'codaset auth login' }
            plain ' in your terminal and follow the link to sign in.'
          end
          dt { 'MCP client' }
          dd do
            plain 'Add this server URL to your client and sign in through your browser.'
            code(class: :@url) { "#{::Oauth.issuer(request)}/mcp" }
          end
        end
      end

      def render_grant(grant)
        id = "disconnect-#{grant.id}"
        scopes = grant.scopes
        code = grant.authorization_code
        origin = ::Oauth.callback_origin(code.redirect_uri) if code
        li(class: :@grant, data: { grant: grant.id }) do
          render_icon(grant.application.uid == ::Oauth::CLI)
          div(class: :@identity) do
            h2 { bdi { grant.client_name } }
            render_source(grant, origin, "source-#{grant.id}")
          end
          details(class: :@permissions) do
            summary { Oauth::Scopes.label(scopes) }
            ul do
              scopes.each { |scope| li(data: { scope: }) { Oauth::Scopes.describe(scope) } }
            end
          end
          button(type: 'button', command: 'show-modal', commandfor: id, class: :@trigger,
                 data: { variant: 'quiet' }, aria: { label: "Disconnect #{grant.client_name}",
                                                     describedby: "source-#{grant.id}" }) do
            'Disconnect'
          end
          render_confirmation(grant, origin, id)
        end
      end

      def render_source(grant, origin, id)
        p(id:, class: :@source) do
          span { origin } if origin
          time(datetime: grant.created_at.iso8601) do
            grant.created_at.utc.strftime('Connected %e %b %Y at %H:%M UTC')
          end
        end
      end

      def render_icon(cli)
        svg(viewBox: '0 0 24 24', width: 22, height: 22, fill: 'none', stroke: 'currentColor',
            stroke_width: 1.75, stroke_linecap: 'round', stroke_linejoin: 'round',
            aria: { hidden: 'true' }) do |s|
          if cli
            s.rect(x: 2, y: 4, width: 20, height: 16, rx: 3)
            s.path(d: 'M6 9l3 3-3 3m6 0h5')
          else
            s.path(d: 'M9 2v5m6-5v5M5 7h14m-2 0v5a5 5 0 0 1-10 0V7m5 10v5')
          end
        end
      end

      def render_confirmation(grant, origin, id)
        dialog(id:, class: :@dialog,
               aria: { labelledby: "#{id}-title", describedby: "#{id}-source #{id}-note" }) do
          h3(id: "#{id}-title") do
            plain 'Disconnect '
            bdi { grant.client_name }
            plain '?'
          end
          render_source(grant, origin, "#{id}-source")
          p(id: "#{id}-note") do
            'This connection will lose access immediately. Your cards and other connections ' \
              'will stay as they are.'
          end
          div(class: :@actions) do
            form(method: 'dialog') do
              button(type: 'submit', autofocus: true, data: { variant: 'quiet' }) { 'Cancel' }
            end
            form(action: view_context.oauth_connection_path(grant.id), method: 'post') do
              input(type: 'hidden', name: '_method', value: 'delete')
              input(type: 'hidden', name: 'authenticity_token',
                    value: view_context.form_authenticity_token)
              button(type: 'submit', data: { variant: 'danger' }) { 'Disconnect' }
            end
          end
        end
      end
  end
end
