# frozen_string_literal: true

class ProjectsController < ApplicationController
  include ControllerConcerns::Crud

  private

    def set_resource = @project = super
    def collection = organisation.projects.order(:name)

    def organisation
      @organisation ||= Current.user.organisations.find(params[:organisation_id])
    end

    def creatable_params = params.expect project: [:name]
    def updatable_params = params.expect project: [:name]
end
