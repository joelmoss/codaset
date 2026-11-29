# frozen_string_literal: true

module Workflows
  class RenameOutcome < Command
    prop :outcome_id, String
    prop :name, String

    def perform = rename!(find_outcome(@outcome_id), @name)
  end
end
