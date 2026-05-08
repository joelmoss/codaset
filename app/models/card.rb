# frozen_string_literal: true

class Card < ApplicationRecord
  include ModelConcerns::Stateful

  belongs_to :project, optional: true

  stateful initial: 'triage',
           graph: {
             'triage' => :any,
             'plan:todo' => :any,
             'plan:doing' => :any,
             'plan:done' => :any,
             'dev:todo' => :any,
             'dev:doing' => :any,
             'dev:done' => :any,
             'qa:todo' => :any,
             'qa:doing' => :any,
             'qa:done' => :any,
             'closed:duplicate' => [],
             'closed:unplanned' => [],
             'closed:complete' => []
           }

  validates :title, presence: true

  def to_s = title
end
