# frozen_string_literal: true

module Workflows
  # The allowed-move grid's quick sets, over the workflow's live statuses in board order:
  #
  # - `all`: every status to every other, which is the same as free movement;
  # - `linear`: each status to the next one, or back to any earlier one;
  # - `none`: nothing, so every status reads "No way out" until moves are ticked.
  #
  # Applying one replaces every move the workflow had, including any left pointing at archived
  # statuses. Callers are commands, which hold the workflow's lock.
  module MovePresets
    PRESETS = %w[all linear none].freeze

    def self.apply(workflow, preset)
      statuses = workflow.statuses.active.in_board_order.to_a
      workflow.allowed_moves.delete_all # rubocop:disable Codaset/BulkCardWrite -- rule rows, under the caller's workflow lock
      rows = statuses.each_with_index.flat_map do |from, index|
        targets(statuses, index, preset).map do |to|
          { workflow_id: workflow.id, from_status_id: from.id, to_status_id: to.id }
        end
      end
      AllowedMove.insert_all!(rows) if rows.any? # rubocop:disable Rails/SkipsModelValidations, Codaset/BulkCardWrite -- rule rows, as above
      rows.size
    end

    # Whether the workflow allows no move between its live statuses: rows left pointing at an
    # archived status allow nothing anybody could make.
    def self.none?(workflow)
      live = workflow.statuses.active.select(:id)
      workflow.allowed_moves.where(from_status_id: live, to_status_id: live).none?
    end

    def self.targets(statuses, index, preset)
      case preset
      when 'all' then statuses - [statuses[index]]
      when 'linear' then statuses[0...index] + Array(statuses[index + 1])
      else []
      end
    end
  end
end
