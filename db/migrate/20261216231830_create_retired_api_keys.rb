# frozen_string_literal: true

class CreateRetiredApiKeys < ActiveRecord::Migration[8.1]
  def change
    create_table :retired_api_keys, id: :string, primary_key: :digest, &:timestamps
  end
end
