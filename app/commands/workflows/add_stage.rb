# frozen_string_literal: true

module Workflows
  class AddStage < Command
    prop :name, String

    def self.editor_section = :stages

    def perform
      record(stage: @name)
      position = (@workflow.stages.maximum(:position) || 0) + 1
      save!(@workflow.stages.new(name: @name, position:))
    end
  end
end
