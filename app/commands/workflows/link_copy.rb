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
    include CopiesParts

    prop :workflow, ::Workflow
    prop :organisation, ::Organisation
    prop :actor, _Nilable(::User)
    prop :organisation_default, _Boolean, default: false

    private

      def perform
        refuse!(:not_a_member, person: @actor.email_address) if !member?
        refuse!(:same_organisation) if @workflow.organisation_id == @organisation.id
        # Shared before any of its parts are read, and held until they are copied (ADR 0005), so an
        # edit or an accepted update landing meanwhile cannot leave the copy half of each.
        lock_in_order!(shared: [@workflow])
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
        copy_parts(@workflow, copy, source_id_of: method(:source_id_of))
        copy
      end

      # The part of the source a copied part stands for: the original source's, through a linked
      # copy.
      def source_id_of(part) = @linked ? part.source_id : part.id
  end
end
