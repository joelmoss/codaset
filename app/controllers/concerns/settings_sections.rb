# frozen_string_literal: true

# Settings are a page for each section (Components::SettingsPage), and a viewer is offered only the
# ones they may use. The page of any other is not found, as if it did not exist. What a section
# does is a command's to refuse regardless.
#
# The controller answers `settings_sections`, the ids of the sections this viewer may use.
module ControllerConcerns::SettingsSections
  extend ActiveSupport::Concern

  included do
    helper_method :settings_sections
    before_action :hide_settings_section
  end

  private

    def hide_settings_section
      section = request.path_parameters[:section]
      return if section.nil? || section.in?(settings_sections)

      raise ActionController::RoutingError, 'Not Found'
    end
end
