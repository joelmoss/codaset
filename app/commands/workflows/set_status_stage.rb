# frozen_string_literal: true

module Workflows
  # Puts a status in a stage, or in none. A stage only groups the statuses that sit side by side,
  # so this changes no position.
  class SetStatusStage < Command
    prop :status_id, String
    prop :stage_id, _Nilable(String)

    def self.editor_section = :status

    def perform
      status = find_status(@status_id)
      stage = @stage_id.presence && find_stage(@stage_id)
      record(status: status.name, stage: stage&.name, variant: stage ? 'on' : 'off')
      status.stage = stage
      save!(status)
    end
  end
end
