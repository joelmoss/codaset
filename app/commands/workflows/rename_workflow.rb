# frozen_string_literal: true

module Workflows
  class RenameWorkflow < Command
    prop :name, String

    def perform
      record(from: @workflow.name, to: @name)
      @workflow.name = @name
      save!(@workflow)
    end
  end
end
