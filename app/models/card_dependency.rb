# frozen_string_literal: true

# One card that must be finished before another (WORKFLOW.md). Written only by Card::AddBlocker and
# Card::RemoveBlocker, which hold its rules, and by Card::Destroy, which takes a deleted card's
# links away.
#
# It says nothing about where either card is: a card is blocked while any of its blockers is open.
class CardDependency < ApplicationRecord
  include ModelConcerns::Syncable

  belongs_to :blocker, class_name: 'Card', inverse_of: :blocked_links
  belongs_to :blocked, class_name: 'Card', inverse_of: :blocker_links

  # Both cards' pages list it.
  def sync_streams(snapshot)
    [snapshot[:blocker_id], snapshot[:blocked_id]].map { Sync::Streams.for_record(it) }
  end
end
