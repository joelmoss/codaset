# frozen_string_literal: true

# Undoes a move, a close or a reopen by running the opposite command (ADR 0004): Card::Move back
# to where the card came from, Card::Reopen, or Card::Close with the outcome it had. The opposite
# passes the same rules as any other action, so an Undo that has become illegal is refused with
# the rules' own reason, and history keeps both the action and its undo.
#
# A move is undone only while the card is still where that move put it — `transition_id` names
# the move's transition — so a stale Undo cannot pull a card back from wherever somebody else has
# put it since. A move into a status that closes the cards arriving in it closed the card too
# (`reopen`); undoing it reopens the card and moves it back in one transaction, so a refused move
# back leaves it closed.
#
# Undoing a change of workflow waits for that command (#87).
class Card::Undo < Card::Command
  ACTIONS = %w[move close reopen].freeze

  prop :action, String
  prop :transition_id, _Nilable(String), default: nil
  prop :status_id, _Nilable(String), default: nil
  prop :reopen, _Boolean, default: false
  prop :outcome_id, _Nilable(String), default: nil

  def perform
    case @action
    when 'move' then undo_move
    when 'close' then adopt(Card::Reopen.call(card: @card, actor: @actor, undo: true))
    when 'reopen' then adopt(Card::Close.call(card: @card, actor: @actor, outcome:, undo: true))
    else refuse!(:undo_unknown)
    end
  end

  private

    def undo_move
      @card.lock!
      stale = @transition_id.blank? || @card.current_transition&.id != @transition_id
      refuse!(:undo_stale) if stale

      adopt(Card::Reopen.call(card: @card, actor: @actor, undo: true)) if @reopen && @card.closed?
      adopt(Card::Move.call(card: @card, actor: @actor, to: @status_id.to_s,
                            metadata: { undo_of: @transition_id }))
    end

    def outcome = @outcome_id.presence && ::Outcome.find_by(id: @outcome_id)

    # The inner command's refusal is this one's, which rolls back whatever an earlier half wrote:
    # the inner call shares this transaction rather than opening its own.
    def adopt(result)
      refuse!(result.reason, **result.interpolations) if result.refused?
      result.warnings.each { |key, interpolations| warn!(key, **interpolations) }
    end
end
