# frozen_string_literal: true

# Reopens a closed card. It changes nothing else: the card is where it was when it was closed.
# Recorded in the card's history (CardEvent) with what it had been closed as, as an undo when
# Card::Undo ran it.
#
# A reopened card counts toward its status's card limit again, so it answers to it as a move into
# the status would: over a limit that warns it is reopened with the warning, at one that blocks it
# is refused. That is judged under the locks a move into the status takes (LockOrder, ADR 0005) —
# the workflow, shared, the status, then the card — so a reopen and a move cannot both take the
# last slot. `moving_on` is for Card::Undo reopening a card it is about to move out of the status
# in the same transaction: it never counts there, so the limit has nothing to say.
class Card::Reopen < Card::Command
  prop :undo, _Boolean, default: false
  prop :moving_on, _Boolean, default: false

  def perform
    status = @card.status
    lock_in_order!(shared: [@card.workflow], statuses: [status], cards: [@card])
    refuse!(:not_closed) if !@card.closed?
    # Moved by the system (a status deleted, a workflow archived) between the read and the lock.
    refuse!(:card_moved) if @card.current_state != status&.id
    check_limit(status) if !@moving_on

    outcome_id = @card.outcome_id
    @card.record_event!('reopen', actor_id: @actor.id, **(@undo ? { undo: true } : {}))
    @card.update!(closed_at: nil, closed_at_unknown: false, outcome: nil, closed_by: nil)
    undo_token('reopen', outcome_id:)
  end

  private

    def check_limit(status)
      occupancy = Card.counted_with(@card).at_status(status).where.not(id: @card.id).count
      result = Workflow::Rules.new(@card.workflow, actor: @actor).check_limit(status, occupancy:)
      refuse!(result.reason, **result.interpolations) if result.refused?
      result.warnings.each { |key, interpolations| warn!(key, **interpolations) }
    end
end
