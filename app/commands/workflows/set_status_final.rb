# frozen_string_literal: true

module Workflows
  # Marks a Done status final or not (ADR 0004). A card in a final status has finished the workflow.
  class SetStatusFinal < Command
    prop :status_id, String
    prop :final, _Boolean

    def self.editor_section = :status

    def perform
      status = find_status(@status_id)
      refuse!(:final_needs_done) if @final && !status.done?

      record(status: status.name, variant: @final ? 'on' : 'off')
      status.final = @final
      save!(status)
    end
  end
end
