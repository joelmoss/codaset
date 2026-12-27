# frozen_string_literal: true

# Settings are a page for each section (Components::SettingsPage), and a viewer is offered only the
# ones they may use. The page of any other is not found, as if it did not exist. What a section
# does is a command's to refuse regardless.
#
# The controller answers `settings_sections`, the ids of the sections this viewer may use, in order.
# `edit` names no section, and is where every link to the settings goes: it is the name section, or
# for a viewer without that one, a redirect to the first they have. With none, it is not found.
module ControllerConcerns::SettingsSections
  extend ActiveSupport::Concern

  included do
    helper_method :settings_sections
    before_action :hide_settings_section
  end

  private

    def hide_settings_section
      return if action_name != 'edit'

      section = request.path_parameters[:section]
      return if (section || 'name').in?(settings_sections)
      return redirect_to_first_section if section.nil? && settings_sections.any?

      raise ActionController::RoutingError, 'Not Found'
    end

    # Keeps a message on its way to the settings, such as why a change was refused.
    def redirect_to_first_section
      flash.keep
      redirect_to url_for(action: :edit, section: settings_sections.first)
    end
end
