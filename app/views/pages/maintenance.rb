# frozen_string_literal: true

module Views
  class Pages::Maintenance < Application
    # Proscenium skips sideloaded assets on a 503 response.
    class Layout < Layouts::Sessions
      def head
        super { include_stylesheet('app/views/layouts/sessions.css') }
      end
    end

    def page_title = 'Maintenance in progress · Codaset'

    def view_template
      h1 { 'Maintenance in progress' }
      p { 'Codaset is updating your workspace. Try signing in again in a few minutes.' }
      a(:button, href: :new_session) { 'Sign in' }
    end
  end
end
