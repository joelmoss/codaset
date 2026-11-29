# frozen_string_literal: true

# Every command that writes a saved card (ADR 0003): Card::Move, Card::Relocate, Card::Close,
# Card::Reopen, Card::Assign and Card::Edit. Nothing else in the app writes those fields.
#
# Each takes the card and the actor it acts for explicitly — the API will call these with no
# session, so nothing here reads `Current` — and refuses an actor who cannot see the card, which
# is Card.visible_to's rule. The card's own save and transition signal its board and its page
# after the transaction (docs/realtime-sync-plan.md), so a command needs nothing extra for that.
#
# Move, Relocate, Close and Reopen answer, as their result's value, the Card::UndoToken that takes
# them back — a reorder, which there is nothing to undo, answers nil.
class Card::Command < ApplicationCommand
  prop :card, ::Card
  prop :actor, ::User

  private

    def run
      refuse!(:not_visible) if @actor.organisation_ids.exclude?(@card.organisation_id)
      perform
    end

    # What Card::Undo needs to take this action back, for a command that offers one to answer: the
    # card's history number as the action left it (ADR 0005), and the values to go back to, which
    # the command read under its locks. Built in the transaction, never from a read after it, which
    # could see somebody else's later change.
    def undo_token(action, **) = ::Card::UndoToken.new(action:, seq: @card.history_seq, **)
end
