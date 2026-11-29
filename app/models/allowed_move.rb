# frozen_string_literal: true

# One move a restricted workflow allows: a card in `from_status` may go to `to_status`. A workflow
# with free movement ignores these rows; one with restricted movement allows nothing else. Both
# statuses belong to the workflow the row does. See Workflow and Workflow::Rules.
class AllowedMove < ApplicationRecord
  belongs_to :workflow
  belongs_to :from_status, class_name: 'Status'
  belongs_to :to_status, class_name: 'Status'

  validates :to_status_id, uniqueness: { scope: :from_status_id }
  validate :statuses_belong_to_workflow

  private

    def statuses_belong_to_workflow
      [from_status, to_status].each do |status|
        errors.add(:base, :status_not_in_workflow) if status && status.workflow_id != workflow_id
      end
    end
end
