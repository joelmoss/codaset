# frozen_string_literal: true

# Signals the occupancy of a status whose card limit blocks, whenever a write changes how many
# open cards of one project it holds.
#
# A card page's panel refuses a move into such a status while it is full (Card::Actions), so the
# page is stale whenever *another* card enters it, leaves it, closes, reopens, is relocated out of
# its project or is destroyed. The page cannot hear any of that on the streams it already has: the
# other card's own stream is not one of them, and the organisation's board stream, which every
# drop bumps, deliberately is not either (Sync::Streams.for_card_page_ids).
#
# So each (project, status) pair gets a stream of its own, `occupancy:<project>:<status>`, and only
# for statuses whose limit blocks — the limit counts one project's open cards (Card.counted_with),
# and nothing else on a card page depends on a count. One XADD per write, however many cards are
# watching the column; the pages subscribed to it refetch their own render, as for any signal.
#
# ## Which positions a write touched
#
# A position is a project and a status, and a write can change either. The project and closure are
# columns, so the snapshot Syncable passes says when they changed. The status is not — it lives in
# the transitions table — so the status a card *left* has to be noted on the way out:
# `lock_for_transition!`, the one place a card's transition is written, notes both ends, the card's
# creation notes where it was placed, and a destroy notes where it stood before `dependent:
# :destroy` takes its transitions away. Deleting a project detaches its cards with a bare UPDATE,
# which no snapshot sees, so Project notes both ends for each of them (`note_detached_from`).
# Noting too much costs a refetch on a page that did not need one; noting too little leaves a panel
# refusing a move that is now allowed.
module Card::OccupancySignals
  extend ActiveSupport::Concern

  included do
    # Prepended, so it runs before the transitions' `dependent: :destroy`: after that, the card's
    # status reads as its workflow's entry status rather than the one it was in.
    before_destroy(prepend: true) { note_positions(project_id, current_state) }

    # Positions are per write. Entries already hold their streams by the time the transaction ends.
    after_commit { @occupancy_positions = nil }
    after_rollback { @occupancy_positions = nil }
  end

  def sync_streams(snapshot)
    super | occupancy_streams(snapshot)
  end

  # This card is about to be taken out of `project_id` without a save of its own (Project's
  # `dependent: :nullify`): an open one leaves that project's count at its status and joins the
  # count of cards with none. Called before the card is buffered, which is when streams are read.
  def note_detached_from(project_id)
    return if closed?

    state = current_state
    note_positions(project_id, state)
    note_positions(nil, state)
  end

  private

    # Records that this write changed the count of `project_id` in each of `status_ids`.
    def note_positions(project_id, *status_ids)
      status_ids.compact.each { occupancy_positions << [project_id, it] }
    end

    def occupancy_positions = @occupancy_positions ||= Set.new

    def occupancy_streams(snapshot)
      positions = occupancy_positions | moved_by_columns(snapshot)
      return [] if positions.empty?

      limited = Status.limit_blocks.where(id: positions.map(&:last)).pluck(:id).to_set
      positions.filter_map do |project_id, status_id|
        Sync::Streams.for_occupancy(status_id, project_id) if limited.include?(status_id)
      end
    end

    # A project change or a close or reopen moves the card between counts without a transition, at
    # the status it is in.
    def moved_by_columns(snapshot)
      before = snapshot.before
      after = snapshot.after
      return [] if after.nil?
      return [] if %w[project_id closed_at].all? { before[it] == after[it] }

      state = current_state
      [[before['project_id'], state], [after['project_id'], state]].uniq
    end
end
