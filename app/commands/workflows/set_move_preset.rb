# frozen_string_literal: true

module Workflows
  # Replaces every allowed move with one of the grid's quick sets (see MovePresets).
  class SetMovePreset < Command
    prop :preset, String

    def self.editor_section = :movement

    def perform
      refuse!(:preset_invalid) if MovePresets::PRESETS.exclude?(@preset)

      record(variant: @preset)
      MovePresets.apply(@workflow, @preset)
    end
  end
end
