# frozen_string_literal: true

module Workflows
  # Ends a linked copy's link to its source (ADR 0004). It is then an ordinary workflow its
  # organisation can edit freely, and a source in its own right: a copy of it links to it.
  class Detach < Command
    def self.allowed_on_linked_copy? = true
    def self.changes_definition? = false

    def perform
      refuse!(:not_linked) if !@workflow.linked?

      record(source: @workflow.source&.name || @workflow.name)
      @workflow.update!(source: nil, source_version: nil)
    end
  end
end
