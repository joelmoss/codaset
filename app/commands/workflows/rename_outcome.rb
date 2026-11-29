# frozen_string_literal: true

module Workflows
  class RenameOutcome < Command
    prop :outcome_id, String
    prop :name, String

    def self.editor_section = :outcomes

    def perform = rename!(find_outcome(@outcome_id), @name)
  end
end
