# frozen_string_literal: true

module Workflows
  # An entry rule: whether a card needs an assignee before anybody moves it into the status.
  class SetStatusRequiresAssignee < Command
    prop :status_id, String
    prop :required, _Boolean

    def self.editor_section = :status

    def perform
      status = find_status(@status_id)
      record(status: status.name, variant: @required ? 'on' : 'off')
      status.requires_assignee = @required
      save!(status)
    end
  end
end
