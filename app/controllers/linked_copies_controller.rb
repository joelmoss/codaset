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
    refused_to = new_linked_copy_path(organisation_id: @organisation.id)
    if workflow.nil?
      return redirect_to refused_to, alert: t('commands.refused.workflow_missing'),
                                     status: :see_other
    end

    result = Workflows::LinkCopy.call(workflow:, organisation: @organisation, actor: Current.user)
    redirect_after_command(result, to: -> { workflow_path(it) }, refused_to:) do
      t('flash.workflows.linked', workflow: workflow.name, organisation: @organisation.name)
    end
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
end
