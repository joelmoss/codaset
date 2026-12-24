# frozen_string_literal: true

# Reviewing an action that needs a person to confirm it (Card::Confirmation), and finishing it. The
# card's page, the board, the CLI and an agent all send people here. The page posts to the action's
# own endpoint, with the digest of what it showed.
class CardConfirmationsController < ApplicationController
  include ControllerConcerns::CardCommandParams

  def show
    @card = Card.visible_to(Current.user).find(params[:card_id])
    @organisation = @card.organisation
    @project = @card.project
    @perform = params[:perform]
    return head :bad_request if CONFIRMABLE.exclude?(@perform)

    result = try_it
    @confirmation = result.interpolations[:confirmation]
    @refusal = @confirmation ? nil : result.message
    @action = @refusal ? nil : describe_action
    @fields = card_command_fields
    @back = url_from(params[:return_to]) || card_path(@card)
  end

  private

    # What the button does, in words: the link may have come from an agent rather than from
    # something the person did here. Only for an action the command allows, so the names are of
    # rows this card can go to.
    def describe_action
      scope = 'cards.confirmation.actions'
      if @perform == 'undo'
        return t(params.expect(undo: [:action])[:action],
                 scope: "#{scope}.undo")
      end
      if @perform == 'close'
        return t('close', scope:, outcome: Outcome.find(params[:outcome_id]).name)
      end

      status = Status.find_by(id: params[:status_id]) || @card.status
      project = Project.find_by(id: params[:project_id])&.name || t('cards.parent.no_project')
      sentence = t(@perform, scope:, status: status.label, project:)
      return sentence if @confirmation.nil?

      "#{sentence} #{t('on_arrival', scope:, outcome: status.arrival_outcome.name)}"
    end

    # Runs the command and takes it back, so what is shown is what the action would be refused with
    # now. Rolling back discards its signals with its writes.
    def try_it
      result = nil
      ApplicationRecord.transaction(requires_new: true) do
        result = run_card_command(@perform, @card)
        raise ActiveRecord::Rollback
      end
      @card.reload
      result
    end
end
