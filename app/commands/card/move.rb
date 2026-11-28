# frozen_string_literal: true

# Moves a card to a status, placed before or after another card there — or, with no anchor, at the
# end of the column. A drop into the status the card is already in is a reorder: no transition,
# and nothing for the rules to judge.
#
# Everything is decided under the locks the write takes, so the answer is about the board as it is
# now, not as it was rendered: the destination status first (NO KEY UPDATE, which serialises moves
# into one column without blocking anything that merely references the status), then the card. The
# rules see the card's current status and the destination's real occupancy, which is what makes
# a blocking card limit hold when two people drop into the last slot at once.
#
# The destination is counted as one project's open cards, the way a card limit is defined (ADR
# 0004); cards with no project count as their own group.
class Card::Move < Command
  def initialize(card:, to:, actor:, before: nil, after: nil)
    super()
    @card = card
    @to_id = to.is_a?(Status) ? to.id : to
    @actor = actor
    @before = before.presence
    @after = after.presence
  end

  def call
    return refused(:not_visible) if !visible?(@card, @actor)
    return refused(:anchor_moved) if @before && @after

    rules = Workflow::Rules.new(@card.workflow, actor: @actor)
    destination = @card.workflow.statuses.find_by(id: @to_id)
    return rules.check(@card, @to_id) if destination.nil? || destination.archived?

    result = nil
    Card.transaction do
      destination.with_lock('FOR NO KEY UPDATE') do
        @card.lock!
        result = write(destination, rules)
        raise ActiveRecord::Rollback if result.refused?
      end
    end
    result
  end

  private

    def write(destination, rules)
      reorder = destination.id == @card.current_state
      return refused(:closed) if @card.closed?

      siblings = column(destination).to_a
      result = reorder ? ok : rules.check(@card, destination, occupancy: siblings.size)
      return result if result.refused?

      index = anchor_index(siblings)
      return refused(:anchor_moved) if index.nil?

      siblings.insert(index, @card)
      @card.update!(board_position: index + 1, updated_at: Time.current)
      @card.transition_to!(destination.id, metadata: { actor_id: @actor.id }) if !reorder
      renumber(siblings)
      result
    end

    # The destination's open cards in this card's project, in board order, the card itself left
    # out — including any beyond what a board displays, so an anchor resolves against the whole
    # column.
    def column(destination)
      Card.where(project_id: @card.project_id, organisation_id: @card.organisation_id,
                 closed_at: nil)
          .at_status(destination).where.not(id: @card.id).in_board_order
    end

    def anchor_index(siblings)
      if @before
        siblings.index { it.id == @before }
      elsif @after
        siblings.index { it.id == @after }&.+(1)
      else
        siblings.size
      end
    end

    # The moving card's own save signals the board after the transaction, so the siblings it
    # pushed along are renumbered without a signal each.
    def renumber(siblings)
      siblings.each_with_index do |card, offset|
        next if card.id == @card.id || card.board_position == offset + 1

        card.update_columns(board_position: offset + 1) # rubocop:disable Rails/SkipsModelValidations
      end
    end
end
