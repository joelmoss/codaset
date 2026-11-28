# frozen_string_literal: true

module Workflows
  class RecolourStatus < Command
    prop :status_id, String
    prop :colour, String

    def perform
      status = find_status(@status_id)
      record(status: status.name, from: status.colour, to: @colour)
      status.colour = @colour
      save!(status)
    end
  end
end
