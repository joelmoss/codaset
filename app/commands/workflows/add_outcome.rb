# frozen_string_literal: true

module Workflows
  class AddOutcome < Command
    prop :name, String
    prop :success, _Boolean, default: false

    def self.editor_section = :outcomes

    def perform
      record(outcome: @name)
      position = (@workflow.outcomes.maximum(:position) || 0) + 1
      save!(@workflow.outcomes.new(name: @name, success: @success, position:))
    end
  end
end
