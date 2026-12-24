# frozen_string_literal: true

# For the commands that can close a card or start it (Card::Close, Card::Move, Card::Relocate,
# Card::Reopen, and Card::Undo through them). A parent with open children is closed, and a card with
# open blockers started, only once somebody has seen which they are. An action that does both asks
# once.
#
# Starting is entering In progress from another category, or by being reopened there. A move within
# In progress is not a start, and a blocker added later does not pause what is under way.
#
# Asked last, after every rule has allowed the action, so a confirmation never stands in for a
# permission or a place in a full column. A move the system makes is no person's choice and asks
# nothing.
module Card::Confirmable
  # `confirmed` is the digest of the Card::Confirmation the person agreed to.
  def self.included(command)
    command.prop :confirmed, command._Nilable(String), default: nil
  end

  private

    # Under the card's lock, which linking a child or a blocker takes too, so none can join unseen.
    # One reopened at the same moment doesn't wait: that is the same as one reopened just after,
    # which nobody is asked about.
    def confirm!(perform, closing: false, starting: false, **params)
      confirmation = Card::Confirmation.new(
        perform:, params:,
        open_children: closing ? listed(@card.children.in_child_order) : [],
        open_blockers: starting ? listed(@card.blockers.order(:created_at, :id)) : []
      )
      return if !confirmation.needed? || confirmation.digest == @confirmed

      refuse!(:confirmation_needed, what: confirmation.summary, confirmation:)
    end

    def listed(cards) = cards.unclosed.with_current_status.preload(:project, :assignee).to_a

    # `reopened` says that the card was closed until this same action reopened it.
    def starts?(destination, reopened: false)
      destination.in_progress? && (reopened || !@card.status&.in_progress?)
    end
end
