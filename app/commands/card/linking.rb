# frozen_string_literal: true

# What Card::AddBlocker and Card::RemoveBlocker share. `card` is the one that is blocked, whichever
# card's page the change was made from.
#
# Either is the other's Undo. `undoing` is then the count the change left behind, and the command
# runs only while it is unchanged (ADR 0005).
module Card::Linking
  include Card::Family

  LINK_ACTIONS = %w[add_blocker remove_blocker].freeze

  def self.included(command)
    command.prop :blocker, ::Card
    command.prop :undoing, command._Nilable(Integer), default: nil
  end

  private

    # The blocker may come from a posted token, so it is checked before it is locked or named.
    def lock_both
      refuse!(:blocker_missing) if @actor.organisation_ids.exclude?(@blocker.organisation_id)
      lock_family(@card, @blocker)
      refuse!(:undo_dependency_changed) if @undoing && @undoing != changes
    rescue ActiveRecord::RecordNotFound
      raise if !::Card.exists?(@card.id)

      refuse!(:blocker_missing)
    end

    # How often this link has been added or removed, from the blocked card's activity.
    def changes
      @card.events.where(action: LINK_ACTIONS)
           .where("details->>'other_card_id' = ?", @blocker.id).count
    end

    # On both cards. Answers what takes it back.
    def record_change(action, mirrored)
      record_link(@card, action, @blocker, undo: !@undoing.nil?)
      record_link(@blocker, mirrored, @card, undo: !@undoing.nil?)
      ::Card::UndoToken.new(action:, link: changes, other_id: @blocker.id)
    end
end
