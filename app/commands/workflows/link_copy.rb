# frozen_string_literal: true

module Workflows
  # Makes a linked copy of a workflow in another organisation (ADR 0004): the organisation's own
  # copy, which records its source and the version of it it is at, so the source's later changes
  # can be offered to it as updates (Workflow::Update).
  #
  # Anyone in both organisations may make one when the workflow is shared with its organisation's
  # members, and anyone in the destination when it is public. A nil actor is Codaset itself, which
  # links a template into every new organisation.
  #
  # Copying a linked copy links to its original source, at the version the copy is at, so an
  # update reaches every copy directly; copying a detached workflow links to the detached one.
  # Each copied part records the source part it stands for (`source_id`), which is how an update
  # finds it again whatever it has been renamed to. Who holds the roles is not copied: that is
  # each organisation's own business.
  class LinkCopy < ApplicationCommand
    prop :workflow, ::Workflow
    prop :organisation, ::Organisation
    prop :actor, _Nilable(::User)
    prop :organisation_default, _Boolean, default: false

    # What a status carries into a copy, and what an update brings level (Workflow::Update).
    STATUS_ATTRIBUTES = %i[name category colour position final requires_assignee card_limit
                           card_limit_blocks].freeze

    private

      def perform
        refuse!(:not_a_member, person: @actor.email_address) if !member?
        refuse!(:same_organisation) if @workflow.organisation_id == @organisation.id
        refuse!(:workflow_not_shared) if !@workflow.copyable_by?(@actor)

        copy = build_copy
        copy.events.create!(actor: @actor, action: 'link_copy', version: copy.version,
                            details: { source: @workflow.name,
                                       organisation: @workflow.organisation.name })
        Sync::Buffer.add(copy, operation: :create)
        copy
      end

      def member? = @actor.nil? || @organisation.members.exists?(@actor.id)

      def build_copy
        @linked = @workflow.linked?
        copy = ::Workflow.create!(
          organisation: @organisation, name: @workflow.name, movement: @workflow.movement,
          organisation_default: @organisation_default,
          source_id: @linked ? @workflow.source_id : @workflow.id,
          source_version: @linked ? @workflow.source_version : @workflow.version
        )
        copy_parts(copy)
        copy
      end

      # The part of the source a copied part stands for: the original source's, through a linked
      # copy.
      def source_id_of(part) = @linked ? part.source_id : part.id

      def copy_parts(copy)
        stages = copy_each(@workflow.stages, copy.stages, :name, :position)
        outcomes = copy_each(@workflow.outcomes.active, copy.outcomes, :name, :success, :position)
        roles = copy_each(@workflow.roles.active, copy.roles, :name, :position)
        statuses = @workflow.statuses.active.includes(:roles).to_h do |status|
          [status.id, copy.statuses.create!(
            **status.slice(*STATUS_ATTRIBUTES).symbolize_keys,
            source_id: source_id_of(status), stage: stages[status.stage_id],
            closes_with_outcome: outcomes[status.closes_with_outcome_id],
            roles: status.roles.filter_map { roles[it.id] }
          )]
        end
        @workflow.allowed_moves.each do |move|
          from = statuses[move.from_status_id]
          to = statuses[move.to_status_id]
          copy.allowed_moves.create!(from_status: from, to_status: to) if from && to
        end
      end

      # `{ original id => copied part }`
      def copy_each(parts, into, *attributes)
        parts.to_h do |part|
          [part.id, into.create!(**part.slice(*attributes).symbolize_keys,
                                 source_id: source_id_of(part))]
        end
      end
  end
end
