# frozen_string_literal: true

# Moving a set of cards off one workflow on to another, which happens whenever something stops
# using a workflow: a project dropping it (Projects::RemoveWorkflow) or the workflow being archived
# (Workflows::ArchiveWorkflow). ADR 0004: the cards move first, and the person sees where each
# lands before they do.
#
# Each card lands at Workflow#status_matching for its status, so the preview (`rows`) and the move
# (`apply!`) cannot disagree. Open and closed cards both move — a closed card keeps its closure but
# may not be left on a workflow nothing uses — through `record_transition!`, because nobody chose
# the destination status card by card.
class Workflow::Switch
  Row = Data.define(:from, :to, :count)

  # `cards` is a relation of the cards to move, all on `from`.
  def initialize(cards:, from:, to:)
    @cards = cards
    @from = from
    @to = to
  end

  # One row per status a card is in, in `from`'s board order, saying where its cards land.
  def rows
    counts = @cards.joins(:transitions).merge(Transition.most_recent)
                   .group('transitions.to_state').count
    @from.statuses.includes(:stage).in_board_order.filter_map do |status|
      count = counts[status.id]
      Row.new(from: status, to: destination(status), count:) if count
    end
  end

  def count = rows.sum(&:count)

  # Moves the cards, and answers how many moved. Every status of both workflows is locked first,
  # in the one order (LockOrder, ADR 0005) — after whatever workflow and projects the caller has
  # locked — so nothing moves a card on to, off or within `from` meanwhile; then the cards are
  # walked in id order, each re-read under its own lock and moved from where it is now.
  def apply!(actor:, source:)
    LockOrder.scope do
      LockOrder.lock!(statuses: [*@from.statuses, *@to.statuses])
      moved = 0
      LockOrder.each_card(@cards, at: @from.statuses.ids) do |card|
        card.record_transition!(destination(card.status).id,
                                metadata: { actor_id: actor&.id, source: })
        moved += 1
      end
      moved
    end
  end

  private

    def destination(status)
      @destinations ||= {}
      @destinations[status&.id] ||= @to.status_matching(status, live:)
    end

    def live = @live ||= @to.statuses.active.in_board_order.includes(:stage).to_a
end
