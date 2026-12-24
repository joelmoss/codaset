# frozen_string_literal: true

# What the commands that add or remove a link between two cards share: Card::AddBlocker and
# Card::RemoveBlocker, Card::AddRelated and Card::RemoveRelated. Each has an `other` card.
#
# The two of a pair are each other's Undo. `undoing` is then the count the change left behind, and
# the command runs only while it is unchanged (ADR 0005).
module Card::Linking
  include Card::Family

  def self.included(command)
    command.prop :undoing, command._Nilable(Integer), default: nil
  end

  private

    # The other card may come from a posted token, so it is checked before it is locked or named.
    def lock_both
      refuse!(:linked_card_missing) if @actor.organisation_ids.exclude?(other.organisation_id)
      lock_family(@card, other)
      refuse!(:undo_linked_card_changed) if @undoing && @undoing != changes
    rescue ActiveRecord::RecordNotFound
      raise if !::Card.exists?(@card.id)

      refuse!(:linked_card_missing)
    end

    def check_organisation
      return if other.organisation_id == @card.organisation_id

      refuse!(:linked_card_elsewhere, card: short(other))
    end

    # How often this link has been added or removed, from this card's activity.
    def changes
      @card.events.where(action: self.class::LINK_ACTIONS)
           .where("details->>'other_card_id' = ?", other.id).count
    end

    # On both cards. Answers what takes it back.
    def record_change(action, mirrored)
      record_link(@card, action, other, undo: !@undoing.nil?)
      record_link(other, mirrored, @card, undo: !@undoing.nil?)
      ::Card::UndoToken.new(action:, link: changes, other_id: other.id)
    end
end
