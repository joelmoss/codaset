# frozen_string_literal: true

class Card < ApplicationRecord
  include ModelConcerns::Stateful

  strip_attributes collapse_spaces: true

  belongs_to :creator, class_name: 'User', inverse_of: :created_cards
  belongs_to :assignee, class_name: 'User', optional: true, inverse_of: :assigned_cards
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

  private

    # Captures the signed-in user's id on transitions made through the attributes API so the audit
    # trail can answer "who moved this card?". Falls back to nil for jobs/console flows where no
    # session is active — the concern persists whatever this returns without inspecting it.
    def transition_metadata = { actor_id: Current.user&.id }
end
