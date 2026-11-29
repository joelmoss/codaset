# frozen_string_literal: true

# Undoes a move, a relocation, a close or a reopen by running the opposite command (ADR 0004):
# Card::Move back to where the card came from, Card::Relocate back to the project, workflow and
# status it left, Card::Reopen, or Card::Close with the outcome it had. The opposite
# passes the same rules as any other action, so an Undo that has become illegal is refused with
# the rules' own reason, and history keeps both the action and its undo.
#
# A move is undone only while the card is still where that move put it — `transition_id` names
# the move's transition — so a stale Undo cannot pull a card back from wherever somebody else has
# put it since. A move into a status that closes the cards arriving in it closed the card too
# (`reopen`); undoing it reopens the card and moves it back in one transaction, so a refused move
# back leaves it closed.
#
# A close or a reopen is undone on the same terms: `transition_id` names the card's transition at
# the time, and an Undo is stale once the card has moved since.
#
# A relocation is undone on the same terms. It may change only the project and write no
# transition, so it is stale too once the card is in another project than `moved_project_id` (nil
# for none). `project_id` is the project to go back to, nil for none; one that is named but no
# longer there is refused, never read as "no project".
class Card::Undo < Card::Command
  ACTIONS = %w[move relocate close reopen].freeze

  prop :action, String
  prop :transition_id, _Nilable(String), default: nil
  prop :status_id, _Nilable(String), default: nil
  prop :reopen, _Boolean, default: false
  prop :outcome_id, _Nilable(String), default: nil
  prop :project_id, _Nilable(String), default: nil
  prop :moved_project_id, _Nilable(String), default: nil

  def perform
    case @action
    when 'move' then undo_move
    when 'relocate' then undo_relocate
    when 'close' then undo_closure { Card::Reopen.call(card: @card, actor: @actor, undo: true) }
    when 'reopen'
      undo_closure { Card::Close.call(card: @card, actor: @actor, outcome:, undo: true) }
    else refuse!(:undo_unknown)
    end
  end

  private

    # Everything the command it runs will lock, taken first, in the one order (LockOrder, ADR 0005):
    # the workflows, the project it goes back to, the status the card is in and the one it goes
    # back to, then the card. The inner command asking for them again is immediate; asking for one
    # not taken here would be an inversion.
    def undo_move
      back_to = ::Status.find_by(id: @status_id)
      lock_in_order!(shared: [@card.workflow, back_to&.workflow],
                     statuses: [@card.status, back_to], cards: [@card])
      refuse!(:undo_stale) if moved_since?

      reopen_closed_on_arrival
      adopt(Card::Move.call(card: @card, actor: @actor, to: @status_id.to_s,
                            metadata: { undo_of: @transition_id }))
    end

    def undo_relocate
      back_to = ::Status.find_by(id: @status_id)
      lock_in_order!(shared: [@card.workflow, back_to&.workflow],
                     projects: [::Project.find_by(id: @project_id.presence,
                                                  organisation_id: @card.organisation_id)],
                     statuses: [@card.status, back_to], cards: [@card])
      refuse!(:undo_stale) if moved_since? || @card.project_id != @moved_project_id.presence

      # Relocate reads a blank status as "keep it", but going back always names one.
      refuse!(:status_missing) if @status_id.blank?

      reopen_closed_on_arrival
      adopt(Card::Relocate.call(card: @card, actor: @actor, project: @project_id.to_s,
                                status: @status_id, metadata: { undo_of: @transition_id }))
    end

    # A close or reopen is undone, like a move, only while the card is where it was then —
    # `transition_id` names its transition at the time — so an old Undo cannot close, or reopen,
    # a card somebody has since moved on. Card::Reopen locks the card's workflow and status, so
    # they are taken first.
    def undo_closure
      lock_in_order!(shared: [@card.workflow], statuses: [@card.status], cards: [@card])
      refuse!(:undo_stale) if moved_since?

      adopt(yield)
    end

    def moved_since? = @transition_id.blank? || @card.current_transition&.id != @transition_id

    def reopen_closed_on_arrival
      return if !@reopen || !@card.closed?

      adopt(Card::Reopen.call(card: @card, actor: @actor, undo: true, moving_on: true))
    end

    def outcome = @outcome_id.presence && ::Outcome.find_by(id: @outcome_id)

    # The inner command's refusal is this one's, which rolls back whatever an earlier half wrote:
    # the inner call shares this transaction rather than opening its own.
    def adopt(result)
      refuse!(result.reason, **result.interpolations) if result.refused?
      result.warnings.each { |key, interpolations| warn!(key, **interpolations) }
    end
end
