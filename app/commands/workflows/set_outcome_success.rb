# frozen_string_literal: true

module Workflows
  class SetOutcomeSuccess < Command
    prop :outcome_id, String
    prop :success, _Boolean

    def self.editor_section = :outcomes

    def perform
      outcome = find_outcome(@outcome_id)
      record(outcome: outcome.name, variant: @success ? 'on' : 'off')
      outcome.success = @success
      save!(outcome)
    end
  end
end
