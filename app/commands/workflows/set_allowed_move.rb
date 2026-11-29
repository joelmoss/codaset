# frozen_string_literal: true

module Workflows
  # Allows one move of a restricted workflow, or stops it: one cell of the editor's grid. It says
  # which rather than toggling, so two people clicking the same cell at once agree on the result.
  class SetAllowedMove < Command
    prop :from_status_id, String
    prop :to_status_id, String
    prop :allowed, _Boolean

    def self.editor_section = :movement

    def perform
      from = find_status(@from_status_id)
      to = find_status(@to_status_id)
      refuse!(:move_to_itself) if from == to

      record(from: from.label, to: to.label, variant: @allowed ? 'on' : 'off')
      moves = @workflow.allowed_moves.where(from_status: from, to_status: to)
      if @allowed
        moves.first || save!(moves.new)
      else
        moves.delete_all # rubocop:disable Codaset/BulkCardWrite -- a rule row, under the workflow lock; the command signals
      end
    end
  end
end
