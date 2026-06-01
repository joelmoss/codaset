# frozen_string_literal: true

class OrganisationsController < ApplicationController
  include ControllerConcerns::Crud
  include ControllerConcerns::CardTabs

  allow_without_membership only: %i[new create]

  def show
    load_card_tabs(within: @organisation)
    super
  end

  private

    def resource_for_create
      super.tap do |organisation|
        organisation.members << Current.user
        organisation.creator = Current.user
      end
    end

    def set_resource = @organisation = super
    def collection = Current.user.organisations.order(:name)

    def creatable_params = params.expect organisation: [:name]
    def updatable_params = params.expect organisation: [:name]
end
