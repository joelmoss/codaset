# frozen_string_literal: true

module Workflows
  # Removes an outcome: archived when a card was closed with it, so that card can still name it,
  # and deleted otherwise. A status that closed cards with it stops doing so. A workflow keeps at
  # least one outcome, or nothing on it could be closed.
  class RemoveOutcome < Command
    prop :outcome_id, String

    def self.editor_section = :outcomes

    def perform
      outcome = find_outcome(@outcome_id)
      refuse!(:last_outcome) if @workflow.outcomes.active.where.not(id: outcome.id).none?

      record(outcome: outcome.name)
      @workflow.statuses.where(closes_with_outcome: outcome)
               .update_all(closes_with_outcome_id: nil) # rubocop:disable Rails/SkipsModelValidations, Codaset/BulkCardWrite -- statuses, under the workflow lock; the command signals
      if Card.exists?(outcome:)
        outcome.update!(archived_at: Time.current)
      else
        outcome.destroy!
      end
    end
  end
end
