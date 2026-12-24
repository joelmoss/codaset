# frozen_string_literal: true

# Closes a card with one of its workflow's outcomes. Closing is orthogonal to position: the card
# keeps its status, and Card::Reopen restores it exactly as it was. Recorded in the card's history
# (CardEvent), as an undo when Card::Undo ran it.
#
# The outcome belongs to the workflow, so the workflow is shared before the card is locked — the
# one lock order (LockOrder, ADR 0005), as a move takes it — and Workflows::RemoveOutcome, which
# locks it for update, either finishes first or waits for the close. The outcome the caller passed
# was read before that lock, so it is read again by id under it: one deleted or archived meanwhile
# is refused, never written as a dangling reference or an archived outcome. A card moved on to
# another workflow meanwhile has outcomes this command holds no lock on, so it is refused too.
class Card::Close < Card::HistoryCommand
  include Card::Confirmable

  prop :outcome, _Nilable(::Outcome)
  prop :undo, _Boolean, default: false

  def perform
    workflow = @card.workflow
    lock_card!(shared: [workflow])
    refuse!(:card_moved) if @card.workflow&.id != workflow&.id
    refuse!(:already_closed) if @card.closed?
    outcome = live_outcome(workflow) || refuse!(:outcome_unavailable)
    confirm!('close', closing: true, outcome_id: outcome.id)

    @card.update!(closed_at: Time.current, outcome:, closed_by: @actor)
    @card.record_event!('close', actor_id: @actor.id, **(@undo ? { undo: true } : {}))
    undo_token('close')
  end

  private

    def live_outcome(workflow)
      @outcome && workflow && ::Outcome.find_by(id: @outcome.id, workflow_id: workflow.id,
                                                archived_at: nil)
    end
end
