# frozen_string_literal: true

module Workflows
  class RenameWorkflow < Command
    prop :name, String

    def perform = rename!(@workflow, @name)
  end
end
