# frozen_string_literal: true

# One entry in a workflow's history: who changed it, when, and what (ADR 0004: "Every change to a
# workflow is recorded, with who and when"). Written by Workflows::Command in the same transaction
# as the change, so an edit and its history row commit or roll back together.
#
# `action` names the command (`rename_status`); `details` holds what the entry reads with, by
# value — the names as they were at the time — so a later rename or archive never rewrites the
# past. It also keeps enough of the before and after for an undo to run the opposite command.
class WorkflowEvent < ApplicationRecord
  belongs_to :workflow
  belongs_to :actor, class_name: 'User', optional: true, inverse_of: false

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }

  validates :action, presence: true

  # "renamed Doing to Building". The actor and the time are rendered beside it.
  # A command whose entry reads two ways (on or off, with or without) records which as `variant`.
  def description
    key = [action, details['variant']].compact.join('.')
    I18n.t(key, scope: 'workflow_events', **details.symbolize_keys,
                default: action.humanize(capitalize: false))
  end
end
