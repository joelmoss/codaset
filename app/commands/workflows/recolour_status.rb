# frozen_string_literal: true

module Workflows
  class RecolourStatus < Command
    prop :status_id, String
    prop :colour, String

    def self.editor_section = :status

    # Colours are per organisation (ADR 0004): a linked copy may choose its own, which its updates
    # then leave alone.
    def self.allowed_on_linked_copy? = true

    # A linked copy's own colour is its own business, so it is never a version of the copy. A
    # source's colour is part of its definition: an update brings its copies' colours level unless
    # they chose their own, so recolouring it is a version they are offered, like any other edit.
    def changes_definition? = !@workflow.linked?

    def perform
      status = find_status(@status_id)
      record(status: status.name, from: status.colour, to: @colour)
      status.colour = @colour
      status.own_colour = true if @workflow.linked?
      save!(status)
    end
  end
end
