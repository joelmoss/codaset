# frozen_string_literal: true

# Says that this card no longer waits for another. Neither card moves.
class Card::RemoveBlocker < Card::Command
  include Card::Linking

  LINK_ACTIONS = Card::AddBlocker::LINK_ACTIONS

  prop :blocker, ::Card

  def perform
    lock_both
    link = CardDependency.find_by(blocker: @blocker, blocked: @card)
    refuse!(:not_blocked_by, blocker: short(@blocker)) if link.nil?

    link.destroy!
    record_change('remove_blocker', 'remove_blocked')
  end

  private

    def other = @blocker
end
