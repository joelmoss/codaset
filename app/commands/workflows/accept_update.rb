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
  # Both are locked at once, in id order (LockOrder, ADR 0005): the copy FOR NO KEY UPDATE, the
  # source shared, so editors of the source wait and other copies accepting at once do not. Every
  # status of the copy is locked next (Workflow::Update#apply!), before its cards are read.
  class AcceptUpdate < Command
    prop :version, Integer

    def self.allowed_on_linked_copy? = true

    def perform
      refuse!(:not_linked) if !@workflow.linked?
      refuse!(:no_update) if @workflow.source.nil?

      # The same object Workflow::Update reads through `copy.source`, so the version it records is
      # the one read under the lock. Held since `run`; this re-reads it.
      lock_in_order!(shared: [@workflow.source])
      refuse!(:no_update) if !@workflow.update_offered?
      refuse!(:update_moved_on) if @workflow.source.version != @version

      update = ::Workflow::Update.new(@workflow)
      record(source: @workflow.source.name, version: @workflow.source.version, count: update.count)
      update.apply!(actor: @actor)
    end

    private

      def shared_workflows = [@workflow.source]
  end
end
