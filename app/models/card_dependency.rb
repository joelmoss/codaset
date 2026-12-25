# frozen_string_literal: true

# One card that must be finished before another (WORKFLOW.md). Written only by Card::AddBlocker and
# Card::RemoveBlocker, which hold its rules, and by Card::Destroy, which takes a deleted card's
# links away. An import writes GitHub's (Seeds::Source::Links).
#
# It says nothing about where either card is: a card is blocked while any of its blockers is open.
class CardDependency < ApplicationRecord
  include ModelConcerns::Syncable

  belongs_to :blocker, class_name: 'Card', inverse_of: :blocked_links
  belongs_to :blocked, class_name: 'Card', inverse_of: :blocker_links

  # Still holding the blocked card up.
  scope :open, -> { joins(:blocker).where(cards: { closed_at: nil }) }

  # Both cards list the link. The board and the blocked card's parent show its blocker count.
  def sync_streams(snapshot)
    streams = [Sync::Streams.for_record(snapshot[:blocker_id]),
               Sync::Streams.for_record(snapshot[:blocked_id]),
               Sync::Streams.for_organisation_board(blocked.organisation_id)]
    streams << Sync::Streams.for_children(blocked.parent_id) if blocked.parent_id
    streams
  end
end
