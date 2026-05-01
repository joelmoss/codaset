# frozen_string_literal: true

class ProjectsController < ApplicationController
  add_breadcrumb :organisation, :organisation
  add_breadcrumb :@project

  def show
    @project = organisation.projects.find(params[:id])
  end

  def new
    @project = organisation.projects.build
  end

  def create
    @project = organisation.projects.build(project_params)
    @project.save

    respond_with @project, location: -> { organisation_project_path(organisation, @project) }
  end

  private

    def organisation
      @organisation ||= Current.user.organisations.find(params[:organisation_id])
    end

    def project_params
      params.expect(project: [:name])
    end
end
