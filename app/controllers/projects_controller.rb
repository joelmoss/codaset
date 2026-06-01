# frozen_string_literal: true

class ProjectsController < ApplicationController
  include ControllerConcerns::Crud
  include ControllerConcerns::CardTabs

  def show
    load_card_tabs(within: @project)
    super
  end

  private

    def set_resource = @project = super
    def collection = organisation.projects.order(:name)

    def location_after_save = [organisation, @resource]
    def collection_route = [organisation]

    def organisation
      @organisation ||= Current.user.organisations.find(params[:organisation_id])
    end

    def creatable_params = params.expect project: [:name]
    def updatable_params = params.expect project: [:name]
end
