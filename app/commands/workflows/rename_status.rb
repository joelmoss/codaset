# frozen_string_literal: true

module Workflows
  class RenameStatus < Command
    prop :status_id, String
    prop :name, String

    def perform
      status = find_status(@status_id)
      record(from: status.name, to: @name)
      status.name = @name
      save!(status)
    end
  end
end
