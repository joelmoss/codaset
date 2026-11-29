# frozen_string_literal: true

module Workflows
  # Turns stages on or off. On adds a first stage when there is none. Off removes every stage; the
  # statuses stay where they are, ungrouped.
  class SetStages < Command
    prop :enabled, _Boolean

    def self.editor_section = :stages

    def perform
      record(variant: @enabled ? 'on' : 'off')
      if @enabled
        refuse!(:stages_already_on) if @workflow.stages.any?

        @workflow.stages.create!(name: I18n.t('workflows.first_stage'), position: 1)
      else
        refuse!(:stages_already_off) if @workflow.stages.none?

        @workflow.stages.destroy_all
      end
    end
  end
end
