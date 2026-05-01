# frozen_string_literal: true

class OrganisationsController < ApplicationController
  allow_without_membership only: %i[new create]
  add_breadcrumb :@organisation, :@organisation

  def show
    @organisation = Current.user.organisations.find(params[:id])

    redirect_to(new_organisation_project_path(@organisation)) if @organisation.projects.none?
  end

  def new
    @organisation = Current.user.created_organisations.build
  end

  def create
    @organisation = Current.user.created_organisations.build(organisation_params)

    Organisation.transaction do
      @organisation.save && @organisation.organisation_memberships.create!(user: Current.user)
    end

    respond_with @organisation
  end

  private

    def organisation_params
      params.expect(organisation: [:name])
    end
end
