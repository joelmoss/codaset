# frozen_string_literal: true

module Workflows
  # Adds a role to the workflow, last in order. Who holds it is each organisation's business (#88).
  class AddRole < Command
    prop :name, String

    def self.editor_section = :roles

    def perform
      record(role: @name)
      position = (@workflow.roles.maximum(:position) || 0) + 1
      save!(@workflow.roles.new(name: @name, position:))
    end
  end
end
