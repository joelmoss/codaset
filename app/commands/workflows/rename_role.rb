# frozen_string_literal: true

module Workflows
  class RenameRole < Command
    prop :role_id, String
    prop :name, String

    def perform
      role = find_role(@role_id)
      record(from: role.name, to: @name)
      role.name = @name
      save!(role)
    end
  end
end
