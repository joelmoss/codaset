# frozen_string_literal: true

# The workflow editor's one write path. Each form in the editor posts the name of a command and its
# parameters; this runs that command as the signed-in user (ADR 0003) and answers with its result.
#
# A plain form submission is redirected back to the editor, at the thing it changed, with the
# outcome as a flash. The editor's script posts with `Accept: application/json` instead and gets
# `{ ok, message, warnings }`: it then refetches its own render, so the page morphs rather than
# reloads.
#
# Any member of the workflow's organisation may reach this; whether they may edit is the command's
# call (Workflows::Command refuses anyone who does not manage the organisation's workflows), so the
# API, MCP server and CLI get the same answer.
class WorkflowEditsController < ApplicationController
  # The commands the editor may run, each with its parameters and their types. Strings unless
  # named otherwise; a blank optional id arrives as nil.
  COMMANDS = {
    'rename_workflow' => [Workflows::RenameWorkflow, { name: :string }],
    'add_status' => [Workflows::AddStatus, { name: :string, category: :string, stage_id: :id }],
    'rename_status' => [Workflows::RenameStatus, { status_id: :string, name: :string }],
    'recolour_status' => [Workflows::RecolourStatus, { status_id: :string, colour: :string }],
    'change_status_category' => [Workflows::ChangeStatusCategory,
                                 { status_id: :string, category: :string }],
    'move_status' => [Workflows::MoveStatus, { status_id: :string, offset: :integer }],
    'set_status_stage' => [Workflows::SetStatusStage, { status_id: :string, stage_id: :id }],
    'set_status_final' => [Workflows::SetStatusFinal, { status_id: :string, final: :boolean }],
    'set_status_closes_with' => [Workflows::SetStatusClosesWith,
                                 { status_id: :string, outcome_id: :id }],
    'delete_status' => [Workflows::DeleteStatus, { status_id: :string, destination_id: :id }],
    'set_stages' => [Workflows::SetStages, { enabled: :boolean }],
    'add_stage' => [Workflows::AddStage, { name: :string }],
    'rename_stage' => [Workflows::RenameStage, { stage_id: :string, name: :string }],
    'move_stage' => [Workflows::MoveStage, { stage_id: :string, offset: :integer }],
    'remove_stage' => [Workflows::RemoveStage, { stage_id: :string }],
    'add_outcome' => [Workflows::AddOutcome, { name: :string }],
    'rename_outcome' => [Workflows::RenameOutcome, { outcome_id: :string, name: :string }],
    'set_outcome_success' => [Workflows::SetOutcomeSuccess,
                              { outcome_id: :string, success: :boolean }],
    'remove_outcome' => [Workflows::RemoveOutcome, { outcome_id: :string }],
    'set_movement' => [Workflows::SetMovement, { movement: :string }],
    'set_allowed_move' => [Workflows::SetAllowedMove,
                           { from_status_id: :string, to_status_id: :string, allowed: :boolean }],
    'set_move_preset' => [Workflows::SetMovePreset, { preset: :string }],
    'set_status_card_limit' => [Workflows::SetStatusCardLimit,
                                { status_id: :string, card_limit: :optional_integer,
                                  blocks: :boolean }],
    'set_status_requires_assignee' => [Workflows::SetStatusRequiresAssignee,
                                       { status_id: :string, required: :boolean }],
    'set_status_roles' => [Workflows::SetStatusRoles, { status_id: :string, role_ids: :ids }],
    'add_role' => [Workflows::AddRole, { name: :string }],
    'rename_role' => [Workflows::RenameRole, { role_id: :string, name: :string }],
    'remove_role' => [Workflows::RemoveRole, { role_id: :string }],
    'set_role_holder' => [Workflows::SetRoleHolder,
                          { role_id: :string, user_id: :string, held: :boolean }],
    'set_sharing' => [Workflows::SetSharing, { sharing: :string }],
    'detach' => [Workflows::Detach, {}],
    'accept_update' => [Workflows::AcceptUpdate, { version: :integer }]
  }.freeze

  MOVEMENT_COMMANDS = %w[set_movement set_allowed_move set_move_preset].freeze
  ROLE_COMMANDS = %w[add_role rename_role remove_role set_role_holder].freeze

  def create
    workflow = Workflow.where(organisation_id: Current.user.organisation_ids)
                       .find(params[:workflow_id])
    command, types = COMMANDS[params[:command]]
    return respond_with_refusal(workflow, I18n.t('commands.refused.unknown_command')) if !command

    result = command.call(workflow:, actor: Current.user, **arguments(types))
    if result.ok?
      respond_with_success(workflow, result)
    else
      respond_with_refusal(workflow, result.message)
    end
  end

  private

    def arguments(types)
      types.to_h do |name, type|
        value = params[name]
        [name, case type
               when :integer then value.to_i
               when :optional_integer then value.presence&.to_i
               when :ids then Array(value).compact_blank.map(&:to_s)
               when :boolean then ActiveModel::Type::Boolean.new.cast(value) || false
               when :id then value.presence
               else value.to_s
               end]
      end
    end

    def respond_with_success(workflow, result)
      respond_to do |format|
        format.json { render json: { ok: true, warnings: result.warning_messages } }
        format.any do
          flash[:notice] = result.warning_messages.first if result.warnings.any?
          redirect_to workflow_path(workflow, anchor:)
        end
      end
    end

    def respond_with_refusal(workflow, message)
      respond_to do |format|
        format.json { render json: { ok: false, message: }, status: :unprocessable_content }
        format.any do
          flash[:alert] = message
          redirect_to workflow_path(workflow, anchor:)
        end
      end
    end

    # Back to what was edited, so a full reload lands where the person was working.
    def anchor
      return 'movement' if MOVEMENT_COMMANDS.include?(params[:command])
      return 'roles' if ROLE_COMMANDS.include?(params[:command])

      if params[:status_id].present? && params[:command] != 'delete_status'
        "status-#{params[:status_id]}"
      elsif params[:outcome_id].present? || params[:command] == 'add_outcome'
        'outcomes'
      elsif params[:stage_id].present? || params[:command].to_s.include?('stage')
        'stages'
      else
        'statuses'
      end
    end
end
