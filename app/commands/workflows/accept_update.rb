# frozen_string_literal: true

module Workflows
  # Brings a linked copy level with its source (ADR 0004), as Workflow::Update previewed it.
  # `version` is the source version the person saw the preview of; if the source has moved on
  # since, they are refused and shown the new one rather than accept changes they have not seen.
  #
  # The source is locked as well as the copy (Workflows::Command locks that), before its version
  # is read and held until the copy is level with it. Without it, an edit to the source committing
  # between the version check and Workflow::Update reading its parts would apply changes nobody
  # previewed, mix two versions, or record a `source_version` the copy does not match.
  #
  # Copy first, then source, and that order cannot cycle: an editor of the source locks only the
  # source, and a source is never itself a linked copy — copying one links to its original, and a
  # linked copy cannot be shared, so nothing can be copied from it.
  class AcceptUpdate < Command
    prop :version, Integer

    def self.allowed_on_linked_copy? = true

    def perform
      refuse!(:not_linked) if !@workflow.linked?
      refuse!(:no_update) if @workflow.source.nil?

      # The same object Workflow::Update reads through `copy.source`, so the version it records is
      # the one read under the lock.
      @workflow.source.lock!
      refuse!(:no_update) if !@workflow.update_offered?
      refuse!(:update_moved_on) if @workflow.source.version != @version

      update = ::Workflow::Update.new(@workflow)
      record(source: @workflow.source.name, version: @workflow.source.version, count: update.count)
      update.apply!(actor: @actor)
    end
  end
end
