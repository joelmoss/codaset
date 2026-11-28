# frozen_string_literal: true

module Workflows
  # Who may make a linked copy of the workflow: nobody outside its organisation, the organisations
  # its members belong to, or anyone (ADR 0004). Per organisation, so a linked copy may set it too:
  # a copy of it links to its original source.
  class SetSharing < Command
    prop :sharing, String

    def self.allowed_on_linked_copy? = true
    def self.changes_definition? = false

    def perform
      refuse!(:sharing_invalid) if !::Workflow.sharings.key?(@sharing)

      record(variant: @sharing)
      @workflow.update!(sharing: @sharing)
    end
  end
end
