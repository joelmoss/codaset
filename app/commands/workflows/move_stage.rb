# frozen_string_literal: true

module Workflows
  # Moves a stage one place earlier or later in the editor's list of stages. A stage only groups,
  # so the board's columns stay where their statuses put them.
  class MoveStage < Command
    prop :stage_id, String
    prop :offset, Integer

    def self.editor_section = :stages

    def perform
      stage = find_stage(@stage_id)
      ordered = @workflow.stages.to_a
      from = ordered.index(stage)
      to = (from + @offset).clamp(0, ordered.size - 1)
      refuse!(:cannot_move_further) if to == from

      ordered.insert(to, ordered.delete_at(from))
      ordered.each_with_index { |each, index| each.update!(position: index + 1) }
      record(stage: stage.name, direction: @offset.negative? ? 'up' : 'down')
      stage
    end
  end
end
