# frozen_string_literal: true

class ApplicationController < ActionController::Base
  self.responder = ApplicationResponder
  respond_to :html

  include Phlexible::Rails::ActionController::ImplicitRender
  include Phlexible::Rails::ActionController::MetaTags

  prepend_around_action :with_dataset_access, if: -> { PrivateAccess.current }
  include ControllerConcerns::Authentication

  # Straight after require_authentication, which reads no table without a session cookie.
  before_action :render_maintenance, if: -> { @replacing }
  include ControllerConcerns::CommandRedirects
  include Proscenium::UI::Breadcrumbs::Control

  layout false
  allow_browser versions: :modern
  meta_tag 'viewport', 'width=device-width, initial-scale=1, shrink-to-fit=no'
  sideload_assets js: { type: 'module' }

  private

    # During replacement, a signed-out request reaches require_authentication, so a private URL
    # gets its usual 404 and nothing reveals the private app. Anything else gets maintenance.
    def with_dataset_access
      Dogfood::Maintenance.with_access do |admitted|
        if admitted
          yield
        elsif !PrivateAccess.current.enabled?
          head :not_found
        elsif cookies.signed[:session_id].blank?
          @replacing = true
          yield
        else
          render_maintenance
        end
      end
    end

    def render_maintenance
      response.headers['X-Robots-Tag'] = 'noindex'
      no_store
      @layout = Views::Pages::Maintenance::Layout
      render Views::Pages::Maintenance.new, status: :service_unavailable
    end

    def phlex_view_path(action_name) = "views/#{controller_path}/#{action_name}"

    # A checkbox or switch's param as true or false; absent is false.
    def boolean_param(key) = ActiveModel::Type::Boolean.new.cast(params[key]) || false
end
