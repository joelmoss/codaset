# frozen_string_literal: true

module Workflows
  class RenameOutcome < Command
    prop :outcome_id, String
    prop :name, String

    def perform
      outcome = find_outcome(@outcome_id)
      record(from: outcome.name, to: @name)
      outcome.name = @name
      save!(outcome)
    end
  end
end
