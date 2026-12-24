# frozen_string_literal: true

# For the commands that can close a card (Card::Close, Card::Move, Card::Relocate, and Card::Undo
# through them). A parent with open children is closed only once somebody has seen which they are.
#
# Asked last, after every rule has allowed the action, so a confirmation never stands in for a
# permission or a place in a full column. A move the system makes closes nothing and asks nothing.
module Card::Confirmable
  # `confirmed` is the digest of the Card::Confirmation the person agreed to.
  def self.included(command)
    command.prop :confirmed, command._Nilable(String), default: nil
  end

  private

    # Under the card's lock, which linking a child takes too, so no child can join unseen.
    # A child reopened at the same moment doesn't wait: that is the same as one reopened just after
    # its parent closed, which nobody is asked about.
    def confirm_closing!(perform, **params)
      open_children = @card.children.where(closed_at: nil).in_child_order.with_current_status
                           .preload(:project, :assignee).to_a
      confirmation = Card::Confirmation.new(perform:, params:, open_children:)
      return if !confirmation.needed? || confirmation.digest == @confirmed

      refuse!(:confirmation_needed, count: open_children.size, confirmation:)
    end
end
