# frozen_string_literal: true

module Workflows
  # Adds a status at the end of the board, or at the end of its stage when it is given one. Takes
  # its category's colour. A Done status is final when the workflow has no final status yet, so a
  # workflow never loses the end of its flow by gaining a status.
  class AddStatus < Command
    prop :name, String
    prop :category, String
    prop :stage_id, _Nilable(String)

    def perform
      refuse!(:category_invalid) if !::Status.categories.key?(@category)

      stage = @stage_id.presence && find_stage(@stage_id)
      statuses = @workflow.statuses.active.in_board_order.to_a
      after = stage && statuses.rfind { it.stage_id == stage.id }
      position = after ? after.position + 1 : (statuses.last&.position || 0) + 1
      shift_from(position)

      status = @workflow.statuses.new(
        name: @name, category: @category, stage:, position:,
        colour: ::Status::DEFAULT_COLOURS.fetch(@category.to_sym),
        final: @category == 'done' && statuses.none?(&:final?)
      )
      record(status: @name, category: ::Status.human_category(@category))
      save!(status)
    end

    private

      def shift_from(position)
        @workflow.statuses.where(position: position..)
                 .update_all('position = position + 1') # rubocop:disable Rails/SkipsModelValidations, Codaset/BulkCardWrite -- statuses, under the workflow lock; the command signals
      end
  end
end
