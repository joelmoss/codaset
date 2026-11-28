# frozen_string_literal: true

module Workflows
  class RecolourStatus < Command
    prop :status_id, String
    prop :colour, String

    # Colours are per organisation (ADR 0004): a linked copy may choose its own, which its updates
    # then leave alone.
    def self.allowed_on_linked_copy? = true

    def perform
      status = find_status(@status_id)
      record(status: status.name, from: status.colour, to: @colour)
      status.colour = @colour
      status.own_colour = true if @workflow.linked?
      save!(status)
    end
  end
end
