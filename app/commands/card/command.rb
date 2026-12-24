# frozen_string_literal: true

# Every command that writes a saved card (ADR 0003): Card::Move, Card::Relocate, Card::Close,
# Card::Reopen, Card::Assign, Card::SetParent and Card::Edit. Nothing else in the app writes those
# fields.
#
# Each takes the card and the actor it acts for explicitly — the API will call these with no
# session, so nothing here reads `Current` — and refuses an actor who cannot see the card, which
# is Card.visible_to's rule. The card's own save and transition signal its board and its page
# after the transaction through Sync::Buffer.
#
# Move, Relocate, Close, Reopen, SetParent, AddBlocker and RemoveBlocker answer, as their result's
# value, the Card::UndoToken that takes them back — a reorder, which there is nothing to undo,
# answers nil.
class Card::Command < ApplicationCommand
  prop :card, ::Card
  prop :actor, ::User

  private

    # The inner command's refusal is this one's, which rolls back whatever an earlier half wrote:
    # the inner call shares this transaction rather than opening its own. Keep the final command's
    # result so callers can report whether the return move itself closed the card on arrival.
    def adopt(result)
      refuse!(result.reason, **result.interpolations) if result.refused?
      result.warnings.each { |key, interpolations| warn!(key, **interpolations) }
      result.value
    end

    def record_activity(action, **details)
      @card.events.create!(action:, actor: @actor, details:)
    end

    def record_comment_activity(action, comment)
      @card.note_comment_activity!
      record_activity(action, comment_id: comment.id)
      comment
    end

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
