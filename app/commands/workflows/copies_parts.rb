# frozen_string_literal: true

module Workflows
  # Copies a workflow's definition into another, empty one: its stages, live outcomes and roles,
  # live statuses with their entry roles, and allowed moves. Never who holds the roles, which is
  # each organisation's own business, nor its history. Shared by a linked copy (Workflows::LinkCopy)
  # and a duplicate (Workflows::DuplicateWorkflow).
  #
  # `source_id_of` answers what each copied part records as the part it stands for: the original's
  # part for a linked copy, which is how an update finds it again (Workflow::Update); nothing for a
  # duplicate, which is independent.
  module CopiesParts
    # What a status carries into a copy, and what an update brings level (Workflow::Update).
    STATUS_ATTRIBUTES = %i[name category colour position final requires_assignee card_limit
                           card_limit_blocks].freeze

    private

      def copy_parts(from, into, source_id_of: ->(_part) {})
        @source_id_of = source_id_of
        stages = copy_each(from.stages, into.stages, :name, :position)
        outcomes = copy_each(from.outcomes.active, into.outcomes, :name, :success, :position)
        roles = copy_each(from.roles.active, into.roles, :name, :position)
        statuses = from.statuses.active.includes(:roles).to_h do |status|
          [status.id, into.statuses.create!(
            **status.slice(*STATUS_ATTRIBUTES).symbolize_keys,
            source_id: @source_id_of.call(status), stage: stages[status.stage_id],
            closes_with_outcome: outcomes[status.closes_with_outcome_id],
            roles: status.roles.filter_map { roles[it.id] }
          )]
        end
        from.allowed_moves.each do |move|
          from_status = statuses[move.from_status_id]
          to_status = statuses[move.to_status_id]
          into.allowed_moves.create!(from_status:, to_status:) if from_status && to_status
        end
      end

      # `{ original id => copied part }`
      def copy_each(parts, into, *attributes)
        parts.to_h do |part|
          [part.id, into.create!(**part.slice(*attributes).symbolize_keys,
                                 source_id: @source_id_of.call(part))]
        end
      end
  end
end
