# frozen_string_literal: true

class OrganisationsController < ApplicationController
  include ControllerConcerns::Crud
  include ControllerConcerns::CardTabs
  include ControllerConcerns::SyncFragment
  include ControllerConcerns::SettingsSections

  syncs :index, :show

  # The model refuses the write either way; this turns a 422 nobody asked for into a 404 on a page
  # that should not be reachable. The actions are named in the method rather than in `only:`
  # because they live in ControllerConcerns::Crud, not here.
  before_action :refuse_personal

  MANAGEMENT_ACTIONS = %w[edit update destroy].freeze

  def show
    load_card_tabs(organisation: @organisation, default: 'open')
    super
  end

  # A rename, which only its admins may make.
  def update
    return super if @organisation.admin?(Current.user)

    redirect_to edit_organisation_path(@organisation), status: :see_other,
                                                       alert: t('commands.refused.not_admin')
  end

  # Only its admins may (Organisations::Destroy). Anyone else goes back to its settings, told why.
  def destroy
    result = Organisations::Destroy.call(organisation: @organisation, actor: Current.user)
    refused_to = edit_organisation_path(@organisation)
    redirect_after_command(result, to: organisations_path, refused_to:) do
      t('flash.organisations.destroy.notice')
    end
  end

  private

    def sync_stream_names = Sync::Streams.for_user(Current.user)

    # All but the list of members is for admins.
    def settings_sections
      return %w[members] if !@organisation.admin?(Current.user)

      %w[name members workflows delete]
    end

    def refuse_personal
      return if !action_name.in?(MANAGEMENT_ACTIONS)

      head :not_found if @organisation.personal?
    end

    def resource_for_create
      super.tap do |organisation|
        organisation.members << Current.user
        organisation.creator = Current.user
      end
    end

    def set_resource = @organisation = super
    def collection = Current.user.organisations.order(:name)

    def creatable_params = params.expect organisation: %i[name starting_template]
    def updatable_params = params.expect organisation: [:name]
end
