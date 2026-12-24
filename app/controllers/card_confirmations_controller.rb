# frozen_string_literal: true

# Reviewing an action that needs a person to confirm it (Card::Confirmation), and finishing it. The
# card's page, the board, the CLI and an agent all send people here. The page posts to the action's
# own endpoint, with the digest of what it showed.
class CardConfirmationsController < ApplicationController
  include ControllerConcerns::CardCommandParams

  ACTIONS = %w[close move relocate undo].freeze

  def show
    @card = Card.visible_to(Current.user).find(params[:card_id])
    @organisation = @card.organisation
    @project = @card.project
    @perform = params[:perform]
    return head :bad_request if ACTIONS.exclude?(@perform)

    result = try_it
    @confirmation = result.interpolations[:confirmation]
    @refusal = @confirmation ? nil : result.message
    @back = url_from(params[:return_to]) || card_path(@card)
  end

  private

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
