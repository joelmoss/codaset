# frozen_string_literal: true

module Workflows
  # Sets or clears a status's card limit: how many of one project's open cards it holds before a
  # move in warns or, when the limit `blocks`, is refused (judged by Workflow::Rules). Clearing the
  # limit clears blocking with it, so a limit added later warns until somebody says otherwise.
  class SetStatusCardLimit < Command
    prop :status_id, String
    prop :card_limit, _Nilable(Integer)
    prop :blocks, _Boolean

    def self.editor_section = :status

    def perform
      status = find_status(@status_id)
      status.card_limit = @card_limit
      status.card_limit_blocks = !@card_limit.nil? && @blocks
      save!(status)

      record(status: status.name, limit: @card_limit, variant:)
      status
    end

    private

      def variant
        return 'off' if @card_limit.nil?

        @blocks ? 'blocks' : 'warns'
      end
  end
end
