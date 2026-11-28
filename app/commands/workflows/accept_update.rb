# frozen_string_literal: true

module Workflows
  # Brings a linked copy level with its source (ADR 0004), as Workflow::Update previewed it.
  # `version` is the source version the person saw the preview of; if the source has moved on
  # since, they are refused and shown the new one rather than accept changes they have not seen.
  class AcceptUpdate < Command
    prop :version, Integer

    def self.allowed_on_linked_copy? = true

    def perform
      refuse!(:not_linked) if !@workflow.linked?
      refuse!(:no_update) if !@workflow.update_offered?
      refuse!(:update_moved_on) if @workflow.source.version != @version

      update = ::Workflow::Update.new(@workflow)
      record(source: @workflow.source.name, version: @version, count: update.count)
      update.apply!(actor: @actor)
    end
  end
end
