# frozen_string_literal: true

module Workflows
  # Who may make a linked copy of the workflow: nobody outside its organisation, the organisations
  # its members belong to, or anyone (ADR 0004). A linked copy may not set it while linked: it may
  # change only who holds its roles and its status colours, so it detaches first.
  class SetSharing < Command
    prop :sharing, String

    def self.changes_definition? = false

    def perform
      refuse!(:sharing_invalid) if !::Workflow.sharings.key?(@sharing)

      record(variant: @sharing)
      @workflow.update!(sharing: @sharing)
    end
  end
end
