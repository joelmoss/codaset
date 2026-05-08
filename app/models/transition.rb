# frozen_string_literal: true

class Transition < ApplicationRecord
  belongs_to :stateable, polymorphic: true

  scope :most_recent, -> { where(most_recent: true) }
  scope :for, lambda { |record|
    where stateable_type: record.class.polymorphic_name, stateable_id: record.id
  }
end
