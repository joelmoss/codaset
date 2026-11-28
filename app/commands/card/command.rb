# frozen_string_literal: true

# Every command that writes a card's status, closure or assignee (ADR 0003): Card::Move,
# Card::Close, Card::Reopen and Card::Assign. Nothing else in the app writes those fields.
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
end
