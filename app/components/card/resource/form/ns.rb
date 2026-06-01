# frozen_string_literal: true

module Components
  class Card::Resource::Form < Application
    include Phlex::Rails::Helpers::FormWith

    register_element :card_form_selectors

    prop :card, ::Card, :positional

    def view_template
      form_with model: @card do |form|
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
          render_project_select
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

      def organisations
        @organisations ||= Current.user.organisations.order(:name).to_a
      end

      # Renders the project select directly in Phlex — `form.select` can't take per-option
      # `data-*` attributes, and we need each option to carry its `data-organisation-id` so the
      # accompanying web component can filter the list to match the selected organisation. The
      # initial disabled/hidden state is rendered server-side here so the form is correct before
      # JS runs; the web component takes over on subsequent org changes.
      def render_project_select
        attrs = { id: 'card_project_id', name: 'card[project_id]', data: { target: 'project' } }
        attrs[:disabled] = true if @card.organisation_id.blank?

        select(**attrs) do
          option(value: '') { 'No project' }
          projects.each { |project| render_project_option(project) }
        end
      end

      def render_project_option(project)
        opts = { value: project.id, data: { organisation_id: project.organisation_id } }
        opts[:selected] = true if project.id == @card.project_id
        if project.organisation_id != @card.organisation_id
          opts[:hidden] = true
          opts[:disabled] = true
        end
        option(**opts) { project.name }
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
