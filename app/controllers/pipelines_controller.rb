# frozen_string_literal: true

class PipelinesController < ApplicationController
  include ControllerConcerns::Crud

  def index
    @pipelines = collection.to_a
    super
  end

  # Deleting a pipeline never deletes the row. It drains every card in it back to triage and
  # archives it, in one transaction — see Pipeline for why nothing is destroyed.
  def destroy
    @resource.drain_and_archive!(actor: Current.user)
    respond_with @resource, location: collection_route
  end

  private

    def set_resource = @pipeline = super

    # `.active` here is what keeps an archived pipeline out of the index, the edit page and every
    # `find` this controller does — an archived one is gone as far as the UI is concerned.
    def collection = project.pipelines.active.in_order

    def collection_route = [organisation, project, :pipelines]

    # Both lookups run through what the viewer can actually reach, so a foreign id is a 404 rather
    # than a permission check somebody can forget to write. Same idiom as ProjectsController.
    def organisation
      @organisation ||= Current.user.organisations.find(params[:organisation_id])
    end

    def project = @project ||= organisation.projects.find(params[:project_id])

    def resource_for_new = collection.new(position: next_position)

    def next_position = (project.pipelines.maximum(:position) || 0) + 1

    def creatable_params = params.expect pipeline: %i[name position]
    def updatable_params = creatable_params
end
