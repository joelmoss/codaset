# frozen_string_literal: true

module Workflows
  # Removes a stage. Its statuses stay, in no stage.
  class RemoveStage < Command
    prop :stage_id, String

    def self.editor_section = :stages

    def perform
      stage = find_stage(@stage_id)
      record(stage: stage.name)
      stage.destroy!
    end
  end
end
