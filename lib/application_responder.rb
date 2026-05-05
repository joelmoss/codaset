# frozen_string_literal: true

class ApplicationResponder < ActionController::Responder
  include Responders::FlashResponder
  include Responders::HttpCacheResponder
  include Phlexible::Rails::Responder

  # Redirects resources to the collection path (index action) instead
  # of the resource path (show action) for POST/PUT/DELETE requests.
  # include Responders::CollectionResponder

  self.error_status = :unprocessable_entity
  self.redirect_status = :see_other

  protected

    # The HTML responder catches MissingTemplate and lands here for the error
    # path. Default behavior re-renders via ActionView (`render :new`) which
    # fails — Phlex views live at app/views/**/*.rb. Render the matching
    # Phlex view instead when one exists.
    def navigation_behavior(error)
      return super if controller.request.get? || !has_errors?

      action = default_action
      if action && controller.respond_to?(:render_plex_view, true) &&
         controller.send(:phlex_view, action.to_s)
        controller.send(:render_plex_view, action: action.to_s, status: error_status)
      else
        super
      end
    end
end
