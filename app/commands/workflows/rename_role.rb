# frozen_string_literal: true

module Workflows
  class RenameRole < Command
    prop :role_id, String
    prop :name, String

    def perform = rename!(find_role(@role_id), @name)
  end
end
