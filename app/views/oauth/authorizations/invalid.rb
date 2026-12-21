# frozen_string_literal: true

module Views
  # A consent request that cannot be honoured: a missing or unknown client, a redirect it did not
  # register, or a consent form that expired or was altered. Nothing here sends the browser on,
  # because the redirect is the part that cannot be trusted.
  class Oauth::Authorizations::Invalid < Application
    def page_title = 'Request not valid'

    def view_template
      h1 { 'This request cannot be completed' }
      p do
        <<~_.squish
          The link that brought you here is incomplete or has expired, or the app it names is not
          one Codaset recognises. Nothing was shared. Go back to the app and connect it again.
        _
      end
      p { a(href: view_context.root_path) { 'Go to Codaset' } }
    end
  end
end
