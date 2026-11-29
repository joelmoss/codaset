# frozen_string_literal: true

module Workflows
  # Moves a status along the board. Status order is free (ADR 0004): neither category nor stage
  # constrains it. Live positions are renumbered 1..n so they stay dense whatever earlier edits
  # left behind.
  class MoveStatus < Command
    prop :status_id, String
    prop :offset, Integer

    def self.editor_section = :status

    def perform
      status = find_status(@status_id)
      ordered = @workflow.statuses.active.in_board_order.to_a
      from = ordered.index(status)
      to = (from + @offset).clamp(0, ordered.size - 1)
      refuse!(:cannot_move_further) if to == from

      ordered.insert(to, ordered.delete_at(from))
      ordered.each_with_index do |each, index|
        next if each.position == index + 1

        each.update_columns(position: index + 1) # rubocop:disable Rails/SkipsModelValidations, Codaset/BulkCardWrite -- statuses, under the workflow lock; the command signals
      end
      record(status: status.name, direction: @offset.negative? ? 'left' : 'right')
      status
    end
  end
end
