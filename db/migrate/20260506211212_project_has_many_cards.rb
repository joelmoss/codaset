# frozen_string_literal: true

class ProjectHasManyCards < ActiveRecord::Migration[8.1]
  def change
    add_reference :cards, :project, null: true, foreign_key: true
  end
end
