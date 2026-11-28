# frozen_string_literal: true

class AddDefaultWorkflowToProjects < ActiveRecord::Migration[8.1]
  def change
    # Required from the start, with no default to backfill from: Codaset has no production data
    # (ADR 0004), and a development database written under pipelines and lanes is reset rather than
    # migrated, because its transitions name lanes that no longer exist.
    add_reference :projects, :default_workflow, type: :uuid, null: false, # rubocop:disable Rails/NotNullColumn
                                                foreign_key: { to_table: :workflows }
  end
end
