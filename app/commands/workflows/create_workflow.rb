# frozen_string_literal: true

module Workflows
  # A new, blank workflow for an organisation (ADR 0004): one status per category — Triage, Not
  # started, In progress, Waiting and a final Done — and one outcome that counts as a success, to
  # shape in the editor from there. Private and free-moving, like any workflow starting out.
  #
  # Only someone who manages the organisation's workflows may make one, and its history opens
  # with who did.
  class CreateWorkflow < ApplicationCommand
    prop :organisation, ::Organisation
    prop :actor, ::User
    prop :name, _Nilable(String)

    CATEGORIES = %i[triage not_started in_progress waiting done].freeze

    private

      def perform
        refuse!(:not_workflow_manager) if !@organisation.manages_workflows?(@actor)

        workflow = blank.create_for!(organisation: @organisation)
        workflow.events.create!(actor: @actor, action: 'create_workflow', version: workflow.version,
                                details: {})
        Sync::Buffer.add(workflow, operation: :create)
        workflow
      end

      # A definition built here rather than listed among the templates: it is nobody's to link to.
      def blank
        ::Workflow::Template.new(
          key: :blank, name: @name.presence || I18n.t('workflows.new_name'), blurb: '',
          stages: [], outcomes: [[I18n.t('workflows.blank_outcome'), true]],
          statuses: CATEGORIES.map { { name: ::Status.human_category(it), category: it } }
        )
      end
  end
end
