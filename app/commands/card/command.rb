# frozen_string_literal: true

# Every command that writes a saved card (ADR 0003): Card::Move, Card::Relocate, Card::Close,
# Card::Reopen, Card::Assign and Card::Edit. Nothing else in the app writes those fields.
#
# Each takes the card and the actor it acts for explicitly — the API will call these with no
# session, so nothing here reads `Current` — and refuses an actor who cannot see the card, which
# is Card.visible_to's rule. The card's own save and transition signal its board and its page
# after the transaction (docs/realtime-sync-plan.md), so a command needs nothing extra for that.
class Card::Command < ApplicationCommand
  prop :card, ::Card
  prop :actor, ::User

  private

    def run
      refuse!(:not_visible) if @actor.organisation_ids.exclude?(@card.organisation_id)
      perform
    end

    # The one lock order every card command keeps: the statuses it touches before the card, and
    # those in id order. Card::Move renumbers a column that may hold a card another writer is
    # moving out, so two moves that cross must take turns on both columns rather than each holding
    # one; Card::Relocate and Card::Undo keep the same order so none of them can invert it.
    # NO KEY UPDATE serialises writers to a column without blocking anything that merely
    # references the status.
    def lock_statuses!(*statuses)
      statuses.compact.uniq(&:id).sort_by(&:id).each { it.lock!('FOR NO KEY UPDATE') }
    end
end
