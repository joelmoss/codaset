# frozen_string_literal: true

module Workflows
  class RenameStage < Command
    prop :stage_id, String
    prop :name, String

    def perform
      stage = find_stage(@stage_id)
      record(from: stage.name, to: @name)
      stage.name = @name
      save!(stage)
    end
  end
end
