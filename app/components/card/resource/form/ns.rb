# frozen_string_literal: true

module Components
  class Card::Resource::Form < Application
    include Phlex::Rails::Helpers::FormWith

    register_element :card_form_selectors

    prop :card, ::Card, :positional

    # Every field this form renders. The values are embedded as they were rendered, so the write
    # can tell an edit from an untouched field — see ControllerConcerns::FieldLevelWrites for why
    # that distinction is the whole point.
    BASELINE_ATTRIBUTES = %i[
      title type description organisation_id project_id assignee_id state
    ].freeze

    def view_template
      form_with model: @card do |form|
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

        # Org and project are linked: project options are filtered to the selected org by the
        # accompanying web component, and the project select is disabled until an org is picked.
        card_form_selectors do
          form.label :organisation
          form.collection_select :organisation_id, organisations, :id, :name,
                                 { include_blank: 'No organisation' },
                                 { data: { target: 'organisation' },
                                   'on-change': 'applyOrgFilter' }

          form.label :project
          render_project_select(form)
        end

        form.label :assignee
        form.collection_select :assignee_id, User.order(:email_address), :id, :email_address,
                               include_blank: 'Unassigned'

        if (states = state_options)
          form.label :state
          form.select :state, states
        end

        hr

        form.submit
      end
    end

    private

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

      # A disabled select submits nothing, so without the hidden field, clearing the organisation
      # would leave the card's existing project_id untouched and the save would fail on Card's
      # `project_matches_organisation` validation. This is Rails' own `include_hidden` trick,
      # which `select` only applies to multiple selects. It has to precede the select — params
      # are last-wins, so an enabled select overrides the blank — and `id: nil` stops it stealing
      # the id the project label's `for` points at.
      def render_project_select(form)
        form.hidden_field :project_id, value: '', id: nil
        form.select :project_id, project_options, { include_blank: 'No project' },
                    { disabled: @card.organisation_id.blank?, data: { target: 'project' } }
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

      # Returns the states this card can move to — its type's own states (movement is free within a
      # type), with its current state included — or nil when no state field should be rendered.
      # Hidden for unsaved records and for cards in the terminal state, where the type's graph
      # permits no further transitions.
      def state_options
        return nil if @card.new_record?

        case @card.resolved_state_graph.fetch(@card.current_state, [])
        in :any         then @card.resolved_state_graph.keys
        in []           then nil
        in [*permitted] then (permitted + [@card.current_state]).uniq
        end
      end
  end
end
