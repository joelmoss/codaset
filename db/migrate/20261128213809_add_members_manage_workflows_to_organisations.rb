# frozen_string_literal: true

class AddMembersManageWorkflowsToOrganisations < ActiveRecord::Migration[8.1]
  def change
    add_column :organisations, :members_manage_workflows, :boolean, default: false, null: false
  end
end
