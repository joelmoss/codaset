# frozen_string_literal: true

module Workflows
  class RenameStage < Command
    prop :stage_id, String
    prop :name, String

    def perform = rename!(find_stage(@stage_id), @name)
  end
end
