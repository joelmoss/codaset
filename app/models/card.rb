# frozen_string_literal: true

class Card < ApplicationRecord
  include ModelConcerns::Stateful

  belongs_to :project, optional: true

  stateful initial: 'pending',
           graph: {
             'pending' => %w[pending_submission failed],
             'pending_submission' => %w[submitted failed],
             'submitted' => %w[paid_out failed],
             'paid_out' => [],
             'failed' => []
           }

  validates :title, presence: true

  def to_s = title
end
