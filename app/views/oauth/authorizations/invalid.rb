# frozen_string_literal: true

module Views
  # A consent request that cannot be honoured: a missing or unknown client, a redirect it did not
  # register, or a consent form that expired or was altered. Nothing here sends the browser on,
  # because the redirect is the part that cannot be trusted.
  class Oauth::Authorizations::Invalid < Application
    def page_title = 'Request not valid'

    def view_template
      h1 { 'Could not connect this app' }
      p { 'The request is invalid or has expired. Codaset did not share any data.' }
      p { 'Return to the app and start a new connection.' }
      a(href: view_context.root_path) { 'Back to Codaset' }
    end
  end
end
