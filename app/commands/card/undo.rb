# frozen_string_literal: true

# Undoes a move, a relocation, a close, a reopen, or a change of parent, blocker or related card by
# running the opposite command (ADR 0004): Card::Move back to where the card came from,
# Card::Relocate back to the project, workflow and status it left, Card::Reopen, Card::Close with
# the outcome it had, Card::SetParent with the parent it had, or the other command of a link's pair
# (Card::Linking). It passes the same rules as any other action, so an Undo that has become illegal
# is refused with the rules' own reason, and history keeps both the action and its undo.
#
# One rule says whether an Undo of the card's position is stale (ADR 0005): `seq` is the card's
# history number as the action left it, and the Undo runs only while the card's is unchanged —
# checked under the card lock, after every lock the opposite command will take. Anything that
# happened to the card since — a move, a system move such as a status deleted, a close, a reopen,
# a relocation, or this Undo itself — has moved the number on. A reorder, an edit or an assignment
# has not, so an Undo survives them. A change of parent has not either, and its own Undo is judged
# by the link alone (Card::UndoParent).
#
# A move into a status that closes the cards arriving in it closed the card too (`reopen`);
# undoing it reopens the card and moves it back in one transaction, so a refused move back leaves
# it closed. `project_id` is the project a relocation goes back to, nil for none; one that is
# named but no longer there is refused, never read as "no project".
class Card::Undo < Card::Command
  include Card::Confirmable

  ACTIONS = %w[move relocate close reopen parent add_blocker remove_blocker add_related
               remove_related].freeze

  prop :action, String
  prop :seq, _Nilable(Integer), default: nil
  prop :status_id, _Nilable(String), default: nil
  prop :reopen, _Boolean, default: false
  prop :outcome_id, _Nilable(String), default: nil
  prop :project_id, _Nilable(String), default: nil
  prop :link, _Nilable(Integer), default: nil
  prop :parent_id, _Nilable(String), default: nil
  prop :after_id, _Nilable(String), default: nil
  prop :before_id, _Nilable(String), default: nil
  prop :position, _Nilable(Integer), default: nil
  prop :other_id, _Nilable(String), default: nil

  def perform
    case @action
    when 'move' then undo_move
    when 'relocate' then undo_relocate
    when 'close'
      undo_closure do
        Card::Reopen.call(card: @card, actor: @actor, undo: true, confirmed: @confirmed)
      end
    when 'reopen'
      undo_closure do
        Card::Close.call(card: @card, actor: @actor, outcome:, undo: true, confirmed: @confirmed)
      end
    when 'parent'
      adopt(Card::UndoParent.call(card: @card, actor: @actor, link: @link, parent_id: @parent_id,
                                  after_id: @after_id, before_id: @before_id,
                                  position: @position))
    when 'add_blocker' then undo_link(Card::RemoveBlocker, :blocker)
    when 'remove_blocker' then undo_link(Card::AddBlocker, :blocker)
    when 'add_related' then undo_link(Card::RemoveRelated, :related)
    when 'remove_related' then undo_link(Card::AddRelated, :related)
    else refuse!(:undo_unknown)
    end
  end

  private

    # What the opposite command asks to have confirmed is finished by this Undo, not by running that
    # command on its own.
    def adopt(result)
      confirmation = result.interpolations[:confirmation]
      return super if confirmation.nil?

      token = ::Card::UndoToken.new(action: @action, seq: @seq, status_id: @status_id,
                                    reopen: @reopen, outcome_id: @outcome_id,
                                    project_id: @project_id)
      confirmation = confirmation.with(perform: 'undo', params: { undo: token.to_params })
      refuse!(result.reason, **result.interpolations, confirmation:)
    end

    # The opposite command checks the count itself, under its own locks.
    def undo_link(opposite, role)
      refuse!(:undo_linked_card_changed) if @link.nil?
      other = ::Card.find_by(id: @other_id) || refuse!(:undo_linked_card_gone)
      adopt(opposite.call(card: @card, actor: @actor, undoing: @link, role => other))
    end

    # Everything the command it runs will lock, taken first, in the one order (LockOrder, ADR 0005):
    # the workflows, both projects, the status the card is in and the one it goes
    # back to, then the card. The inner command asking for them again is immediate; asking for one
    # not taken here would be an inversion.
    def undo_move
      back_to = ::Status.find_by(id: @status_id)
      lock_in_order!(shared: [@card.workflow, back_to&.workflow],
                     statuses: [@card.status, back_to], cards: [@card])
      refuse_stale!

      reopened = closed_on_arrival?
      reopen_closed_on_arrival if reopened
      adopt(Card::Move.call(card: @card, actor: @actor, to: @status_id.to_s, reopened:,
                            confirmed: @confirmed, metadata: { undo_of: @undone_transition_id }))
    end

    def undo_relocate
      back_to = ::Status.find_by(id: @status_id)
      projects = @card.organisation.projects.where(id: [@card.project_id, @project_id]).to_a
      begin
        lock_in_order!(shared: [@card.workflow, back_to&.workflow], projects:,
                       statuses: [@card.status, back_to], cards: [@card])
      rescue ActiveRecord::RecordNotFound => e
        # Either project deleted while this waited leaves nothing to go back to as it was.
        raise if e.model != 'Project'

        refuse!(:undo_stale)
      end
      refuse_stale!

      # Relocate reads a blank status as "keep it", but going back always names one.
      refuse!(:status_missing) if @status_id.blank?

      reopened = closed_on_arrival?
      reopen_closed_on_arrival if reopened
      adopt(Card::Relocate.call(card: @card, actor: @actor, project: @project_id.to_s,
                                status: @status_id, confirmed: @confirmed, reopened:,
                                metadata: { undo_of: @undone_transition_id }))
    end

    # Card::Reopen locks the card's workflow and status, so they are taken first. Card::Close
    # shares the workflow too, and the outcome a reopen's undo closes with is read in the block, so
    # only once it is held: one removed meanwhile is refused, by Close's own re-read.
    def undo_closure
      lock_in_order!(shared: [@card.workflow], statuses: [@card.status], cards: [@card])
      refuse_stale!

      adopt(yield)
    end

    # Under the card lock, once, before the opposite command moves the number on itself. While it
    # is unchanged the card's current transition is the one the action left it at, which the
    # transition the Undo writes names as `undo_of`, for the history to read.
    def refuse_stale!
      refuse!(:undo_stale) if @seq.nil? || @card.history_seq != @seq
      @undone_transition_id = @card.current_transition&.id
    end

    def closed_on_arrival? = @reopen && @card.closed?

    def reopen_closed_on_arrival
      adopt(Card::Reopen.call(card: @card, actor: @actor, undo: true, moving_on: moving_on?,
                              confirmed: @confirmed))
    end

    # The reopen may skip its card limit only because the opposite action then takes the card out
    # of what that limit counts — its status, in its project. An Undo, edited or not, that would
    # leave the card where it is reopens it like any other reopen, and answers to the limit.
    def moving_on?
      return true if @status_id.present? && @status_id != @card.current_state

      @action == 'relocate' && @project_id.presence != @card.project_id
    end

    def outcome = @outcome_id.presence && ::Outcome.find_by(id: @outcome_id)
end
