# frozen_string_literal: true

# The gallery (ADR 0004): Codaset's templates, and the workflows shared with you from your other
# organisations or made public, each linked into one of your organisations as a linked copy by
# Workflows::LinkCopy, which judges who may.
class LinkedCopiesController < ApplicationController
  before_action :set_organisation

  def new
    @organisations = Current.user.organisations.order(:personal, :name).to_a
    @templates = Workflow::Template::ALL.values.map { [it, it.workflow] }
    @shared = Workflow.copyable_by(Current.user)
                      .where.not(organisation_id: [@organisation.id, Organisation.codaset.id])
                      .includes(:organisation, :statuses).order(:name).to_a
  end

  def create
    workflow = Workflow.find_by(id: params[:workflow_id])
    return refuse(t('commands.refused.workflow_missing')) if workflow.nil?

    result = Workflows::LinkCopy.call(workflow:, organisation: @organisation, actor: Current.user)
    return refuse(result.message) if result.refused?

    flash[:notice] = t('flash.workflows.linked', workflow: workflow.name,
                                                 organisation: @organisation.name)
    redirect_to workflow_path(result.value), status: :see_other
  end

  private

    def set_organisation
      organisations = Current.user.organisations
      @organisation = if params[:organisation_id]
                        organisations.find(params[:organisation_id])
                      else
                        organisations.order(:personal, :name).first
                      end
    end

    def refuse(message)
      flash[:alert] = message
      redirect_to new_linked_copy_path(organisation_id: @organisation.id), status: :see_other
    end
end
