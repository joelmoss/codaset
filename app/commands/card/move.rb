# frozen_string_literal: true

# Moves a card to a status, placed before or after another card there — or, with no anchor, at the
# end of the column. A drop into the status the card is already in is a reorder: no transition,
# and nothing for the rules to judge.
#
# Everything is decided under the locks the write takes, so the answer is about the board as it is
# now, not as it was rendered: the workflow, shared, then the column the card leaves and the column
# it joins, in id order, so moves that cross take turns, then the card (LockOrder, ADR 0005). The
# rules (Workflow::Rules) are built under those locks and see the card's current status and the
# destination's real occupancy, which is what makes a blocking card limit hold when two people drop
# into the last slot at once.
#
# Each status has one card order, shared by every board that shows it (ADR 0004): the anchors
# resolve against, and the renumbering runs over, the status's whole column across every project
# using its workflow, so a reorder on the organisation-wide board is the order on each project's.
# The destination is counted as one project's open cards for a card limit, the way a limit is
# defined; cards with no project count as their own group. The move itself goes through
# Card#transition_to!, so a status that closes the cards arriving in it closes this one.
class Card::Move < Card::Command
  include Card::Confirmable

  prop :to, _Union(String, ::Status)
  prop :before, _Nilable(String), default: nil
  prop :after, _Nilable(String), default: nil
  # Recorded on the transition beside the actor — Card::Undo names the move it undoes.
  prop :metadata, Hash, default: -> { {} }
  # Card::Undo reopened the card first, in this transaction.
  prop :reopened, _Boolean, default: false

  def perform
    before = @before.presence
    after = @after.presence
    refuse!(:anchor_moved) if before && after

    # The workflow, shared, so an edit to its rules waits for the move and the move judges the
    # rules as they are now; then the column it leaves and the column it joins; then the card — the
    # one lock order (LockOrder). Its status and the destination are read before the card is
    # locked. A card somebody moved meanwhile into the destination is simply a reorder now; moved
    # anywhere else, its status is one this command holds no lock on, and locking it after the
    # card would invert the order, so it is refused.
    workflow = @card.workflow
    to_id = @to.is_a?(Status) ? @to.id : @to
    destination = workflow.statuses.active.find_by(id: to_id)
    source = @card.status
    lock_in_order!(shared: [workflow], statuses: [source, destination], cards: [@card])
    rules = Workflow::Rules.new(workflow, actor: @actor)
    adopt(rules.check(@card, to_id)) if destination.nil?
    refuse!(:status_missing) if destination.archived?
    refuse!(:card_moved) if [source&.id, destination.id].exclude?(@card.current_state)
    write(destination, rules, before:, after:)
  rescue ModelConcerns::Stateful::InvalidTransition
    # The card's project changed under it between reading the destination and the graph check
    # under the card lock. Somebody got there first; nothing is broken.
    refuse!(:status_missing)
  end

  private

    # Answers the token that undoes the move, back to the status the card was in under the locks —
    # closed now only if the move closed it, since a closed card is refused above.
    def write(destination, rules, before:, after:)
      from = @card.current_state
      reorder = destination.id == from
      refuse!(:closed) if @card.closed?

      siblings = column(destination).to_a
      if !reorder
        occupancy = siblings.count { it.project_id == @card.project_id }
        adopt(rules.check(@card, destination, occupancy:))
      end

      index = anchor_index(siblings, before:, after:)
      refuse!(:anchor_moved) if index.nil?
      if !reorder
        confirm!('move', closing: !destination.arrival_outcome.nil?,
                         starting: starts?(destination, reopened: @reopened),
                         status_id: destination.id, before_card_id: before, after_card_id: after)
      end

      siblings.insert(index, @card)
      @card.update!(board_position: index + 1, updated_at: Time.current)
      if !reorder
        @card.transition_to!(destination.id, metadata: { **@metadata, actor_id: @actor.id })
      end
      renumber(siblings)
      undo_token('move', status_id: from, reopen: @card.closed?) if !reorder
    end

    # The destination's open cards, every project's, in board order, the card itself left out —
    # including any beyond what a board displays, so an anchor resolves against the whole column.
    def column(destination)
      Card.where(organisation_id: @card.organisation_id, closed_at: nil)
          .at_status(destination).where.not(id: @card.id).in_board_order
    end

    def anchor_index(siblings, before:, after:)
      if before
        siblings.index { it.id == before }
      elsif after
        siblings.index { it.id == after }&.+(1)
      else
        siblings.size
      end
    end

    # The moving card's own save signals the board after the transaction, so the siblings it
    # pushed along are renumbered without a signal each.
    def renumber(siblings)
      siblings.each_with_index do |card, offset|
        next if card.id == @card.id || card.board_position == offset + 1

        card.update_columns(board_position: offset + 1) # rubocop:disable Rails/SkipsModelValidations, Codaset/BulkCardWrite -- under the destination's status lock; the moved card's save signals
      end
    end
end
