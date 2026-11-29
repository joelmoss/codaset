# frozen_string_literal: true

module Workflows
  # Close-on-arrival: every card a person moves into the status is closed with this outcome, or
  # with none to stop. See Card#transition_to!.
  class SetStatusClosesWith < Command
    prop :status_id, String
    prop :outcome_id, _Nilable(String)

    def self.editor_section = :status

    def perform
      status = find_status(@status_id)
      outcome = @outcome_id.presence && find_outcome(@outcome_id)
      record(status: status.name, outcome: outcome&.name, variant: outcome ? 'on' : 'off')
      status.closes_with_outcome = outcome
      save!(status)
    end
  end
end
