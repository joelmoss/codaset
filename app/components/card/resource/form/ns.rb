# frozen_string_literal: true

module Components
  class Card::Resource::Form < Application
    include Phlex::Rails::Helpers::FormWith

    register_element :card_form_selectors

    prop :card, ::Card, :positional
    # Given for a new child, which is created in its parent's organisation.
    prop :parent, _Nilable(::Card), default: nil

    # Every field this form renders. The values are embedded as they were rendered, so the write
    # can tell an edit from an untouched field — see ControllerConcerns::FieldLevelWrites for why
    # that distinction is the whole point.
    # No `state`: this form does not render a position control, so there is no baseline for one.
    # Leaving it in would have `baseline_filtered` compare an Advance or Pause post against a
    # value this form never showed, and drop the write silently — see FieldLevelWrites.
    BASELINE_ATTRIBUTES = ::Card::EDITABLE_ATTRIBUTES

    def view_template
      form_with model: @card, url: form_url do |form|
        render_baseline
        if @card.errors.any?
          ul do
            @card.errors.full_messages.each { |msg| li { msg } }
          end
        end

        form.label :title
        form.text_field :title, required: true, autofocus: true

        form.label :type
        form.select :type, ::Card.types.keys, { prompt: 'Select a type' },
                    { required: true }

        form.label :description
        form.text_area :description

        # Org, project and assignee are linked: the accompanying web component filters the project
        # and assignee options down to the selected organisation.
        #
        # The organisation select is disabled once the card exists, because Card fixes the
        # organisation at creation. A disabled select submits nothing, so an edit never carries
        # the value at all — the model validation is there for hand-crafted posts, not for this
        # form. It is disabled for a new child too, whose organisation is its parent's. It is the
        # only control here that is ever disabled.
        card_form_selectors do
          form.label :organisation_id, 'Organisation'
          form.collection_select :organisation_id, organisations, :id, :name,
                                 {},
                                 { disabled: @card.persisted? || @parent.present?,
                                   data: { target: 'organisation' },
                                   'on-change': 'applyOrgFilter' }

          if @card.new_record?
            form.label :project_id, 'Project'
            render_project_select(form)
          else
            render_project_link
          end

          # A new child starts unassigned.
          if @parent.nil?
            form.label :assignee_id, 'Assignee'
            render_assignee_select(form)
          end

          if @card.new_record?
            form.label :starting_workflow_id, 'Workflow'
            render_workflow_select(form)
          end
        end

        hr

        form.submit
      end
    end

    private

      def form_url
        return view_context.card_children_path(@parent) if @parent

        @card.persisted? ? view_context.card_path(@card) : view_context.cards_path
      end

      # Rendered values, verbatim, under a key nothing permits — the controller reads it
      # out-of-band with `params.dig`, so it can never be assigned to the record by accident.
      #
      # Only for a persisted card: there is nothing to clobber on create, and `state` on a new
      # record is the initial state rather than anything the user saw.
      #
      # `.to_s` on both sides of the comparison. A nil `assignee_id` has to render as "" because
      # that is what the select submits for "Unassigned"; rendering nil would make every unchanged
      # blank look like an edit and reintroduce the clobber it exists to stop.
      def render_baseline
        return if @card.new_record?

        BASELINE_ATTRIBUTES.each do |attribute|
          input(type: 'hidden', name: "card[_baseline][#{attribute}]",
                value: @card.public_send(attribute).to_s)
        end
      end

      def organisations
        @organisations ||= Current.user.organisations.order(:name).to_a
      end

      # Always enabled, and always submitting: `include_blank` is what "no project" posts, so
      # clearing one is an ordinary write rather than an absent param. This used to carry a hidden
      # blank field in front of it, from when the select was disabled for a card with no
      # organisation — there is no such card now, nothing disables this control, and a hidden
      # field the select always overrode was only ever dead weight.
      def render_project_select(form)
        form.select :project_id, project_options, { include_blank: 'No project' },
                    { data: { target: 'project' }, 'on-change': 'applyProjectFilter' }
      end

      # A saved card changes project on the relocation page, through Card::Relocate: a project that
      # does not use the card's workflow means picking one of its workflows and a status there
      # (ADR 0004), which a select on this form could not ask. The organisation and assignee
      # selects filter on `data-target="project"`'s value, so the hidden field carries it.
      def render_project_link
        input(type: 'hidden', id: 'card_current_project_id', value: @card.project_id.to_s,
              data: { target: 'project' })
        p(class: :@project) do
          span(class: :@project_label) { 'Project' }
          plain @card.project&.name || 'No project'
          plain ' · '
          a(href: view_context.relocation_card_path(@card)) do
            'Move to another project or workflow'
          end
        end
      end

      # The workflow a new card starts on: blank for its project's default, else one its project
      # uses — or, with no project, one of its organisation's (ADR 0004). Every option carries the
      # organisation it belongs to and the projects using it, so the web component can filter it
      # as the project changes; options that do not fit the rendered selection start hidden.
      def render_workflow_select(form)
        form.select :starting_workflow_id, workflow_options,
                    { include_blank: "The project's default" },
                    { data: { target: 'workflow' } }
      end

      def workflow_options
        workflows.map do |workflow|
          project_ids = workflow.project_workflows.map(&:project_id)
          fits = if @card.project_id
                   project_ids.include?(@card.project_id)
                 else
                   workflow.organisation_id == @card.organisation_id
                 end
          attrs = { data: { organisation_id: workflow.organisation_id,
                            project_ids: project_ids.join(' ') } }
          attrs.update(hidden: true, disabled: true) if !fits
          [workflow.name, workflow.id, attrs]
        end
      end

      def workflows
        ::Workflow.active.where(organisation_id: organisations.map(&:id))
                  .includes(:project_workflows).order(:name).to_a
      end

      # `[text, value, html_attributes]` triples, so every option carries its own
      # `data-organisation-id` for the web component to filter on. Options outside the selected
      # org are rendered hidden and disabled server-side, so the form is already correct before JS
      # runs; the web component takes over on subsequent org changes.
      def project_options
        projects.map do |project|
          attrs = { data: { organisation_id: project.organisation_id } }
          if project.organisation_id != @card.organisation_id
            attrs[:hidden] = true
            attrs[:disabled] = true
          end

          [project.name, project.id, attrs]
        end
      end

      def projects
        @projects ||= ::Project.where(organisation_id: organisations.map(&:id)).order(:name).to_a
      end

      # Assignees are filtered to the selected organisation for the same reason projects are, and
      # by the same mechanism: every option carries its org id, options outside the selection are
      # rendered hidden and disabled so the form is correct before any JavaScript runs, and the
      # web component takes over on subsequent changes.
      #
      # A personal organisation has exactly one member, so its cards offer only their owner.
      def render_assignee_select(form)
        form.select :assignee_id, assignee_options, { include_blank: 'Unassigned' },
                    { data: { target: 'assignee' } }
      end

      # `[text, value, html_attributes]` triples, one entry per (user, organisation) pair, so a
      # user who belongs to two of the viewer's organisations can be offered under either.
      def assignee_options
        memberships.map do |membership|
          attrs = { data: { organisation_id: membership.organisation_id } }
          if membership.organisation_id != @card.organisation_id
            attrs[:hidden] = true
            attrs[:disabled] = true
          end

          [membership.user.email_address, membership.user_id, attrs]
        end
      end

      def memberships
        @memberships ||= OrganisationMembership
                         .where(organisation_id: organisations.map(&:id))
                         .includes(:user).order('users.email_address').to_a
      end
  end
end
