# frozen_string_literal: true

module Workflows
  class RenameStatus < Command
    prop :status_id, String
    prop :name, String

    def perform = rename!(find_status(@status_id), @name)
  end
end
