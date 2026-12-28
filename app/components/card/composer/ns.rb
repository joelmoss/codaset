# frozen_string_literal: true

module Components
  # The form for a new card, or a new child of `parent`: where it goes, what it says, and then its
  # type, assignee and workflow, with the status it will start in beside the button.
  #
  # The place is one choice, because a project decides the organisation: it posts as `place`,
  # "organisation:project" (CardsController#place_params). A child is created in its parent's
  # organisation, so its form asks for the project alone, and it starts unassigned.
  #
  # Every person and workflow the viewer could pick is rendered, and those that don't fit the place
  # are hidden and disabled, so the form is right before any script runs. The script (ns.js) keeps
  # it right as the place changes. The model has the last word either way.
  class Card::Composer < Application
    include Phlex::Rails::Helpers::FormWith

    register_element :card_composer

    Place = Data.define(:organisation, :project) do
      def workflow_ids
        project&.project_workflows&.map(&:workflow_id)
      end

      def default_workflow_id
        project ? project.default_workflow_id : organisation.default_workflow&.id
      end
    end

    prop :card, ::Card, :positional
    prop :parent, _Nilable(::Card), default: nil

    def view_template
      card_composer(class: :@base, data: { unsaved: @card.errors.any? }) do
        form_with(model: @card, url: form_url, scope: :card, class: css_module(:panel),
                  data: { target: 'form' }, aria: { labelledby: 'composer_title' }) do
          render_head
          render_errors
          render_writing
          render_properties
          render_foot
        end
      end
    end

    private

      def t(key, **) = I18n.t(key, scope: 'cards.composer', **)

      def form_url
        @parent ? view_context.card_children_path(@parent) : view_context.cards_path
      end

      def render_head
        div(class: :@head) do
          h1(id: 'composer_title') { t(@parent ? 'child_title' : 'title') }
          span(aria: { hidden: 'true' }) { t('in') }
          pill('card_place', t('project')) do
            select(id: 'card_place', name: @parent ? 'card[project_id]' : 'place',
                   data: { target: 'place' }, 'on-change': 'move') { render_places }
          end
          render_expand
        end
      end

      def render_expand
        button(type: 'button', class: :@expand, data: { variant: 'quiet', target: 'expand' },
               'on-click': 'expand') do
          svg(viewBox: '0 0 24 24', width: 16, height: 16, fill: 'none', stroke: 'currentColor',
              stroke_width: 1.8, aria: { hidden: 'true' }) do |s|
            s.path(d: 'M14 4h6v6M20 4l-7 7M10 20H4v-6M4 20l7-7', stroke_linecap: 'round',
                   stroke_linejoin: 'round')
          end
          span(class: :@when_small) { t('expand') }
          span(class: :@when_large) { t('collapse') }
        end
      end

      def render_errors
        return if @card.errors.empty?

        ul(class: :@errors, role: 'alert') do
          @card.errors.full_messages.each { |message| li { message } }
        end
      end

      def render_writing
        div(class: :@writing) do
          label(for: 'card_title', class: :@visually_hidden) { t('title_label') }
          # A textarea, so a long title wraps instead of running out of sight. The script keeps it
          # to one line.
          textarea(id: 'card_title', name: 'card[title]', class: :@title, rows: 1, required: true,
                   autofocus: true, placeholder: t('title_placeholder'), enterkeyhint: 'next',
                   aria: { invalid: ('true' if @card.errors.include?(:title)) },
                   data: { target: 'title' }, 'on-input': 'joinLines') { @card.title }
          label(for: 'card_description', class: :@visually_hidden) { t('description') }
          render Components::MarkdownEditor.new(
            id: 'card_description', name: 'card[description]', value: @card.description,
            placeholder: t('description_placeholder'), bare: true
          )
        end
      end

      def render_properties
        div(class: :@properties) do
          render_type
          render_assignee if @parent.nil?
          render_workflow
        end
      end

      def render_type
        fieldset do
          legend(class: :@visually_hidden) { t('type') }
          ::Card.types.each_key do |type|
            label do
              input(type: 'radio', name: 'card[type]', value: type, required: true,
                    checked: @card.type == type)
              span(class: :@type_icon, data: { type: }, aria: { hidden: 'true' })
              plain type.capitalize
            end
          end
        end
      end

      def render_assignee
        pill('card_assignee_id', t('assignee')) do
          select(id: 'card_assignee_id', name: 'card[assignee_id]', data: { target: 'assignee' }) do
            option(value: '') { t('unassigned') }
            organisations.each { render_people(it) }
          end
        end
      end

      # You first. Two people whose names read the same are told apart by their addresses.
      def render_people(organisation)
        here = organisation == place.organisation
        names = organisation.members.index_with { Card::Person.display_name(it) }
        shared = names.values.tally
        names.sort_by { |user, name| [user == Current.user ? 0 : 1, name] }.each do |user, name|
          label = user == Current.user ? t('you') : name
          label = user.email_address if shared[name] > 1
          option(value: user.id, selected: here && user.id == @card.assignee_id, hidden: !here,
                 disabled: !here, data: { organisation_id: organisation.id }) { label }
        end
      end

      # Blank is the place's default, so the default is not offered twice, and with nothing else to
      # pick there is nothing to ask.
      def render_workflow
        pill('card_starting_workflow_id', t('workflow'), hidden: workflows.none? { offered?(it) },
                                                         data: { target: 'workflowPill' }) do
          # A child keeps its parent's workflow in any project that offers it (WORKFLOW.md), so the
          # script is told which that is, even while it is the blank option.
          select(id: 'card_starting_workflow_id', name: 'card[starting_workflow_id]',
                 data: { target: 'workflow', chosen: (starting_workflow&.id if @parent) },
                 'on-change': 'choose') do
            option(value: '') { default_workflow&.name }
            workflows.each do |workflow|
              offered = offered?(workflow)
              option(value: workflow.id, selected: offered && workflow == starting_workflow,
                     hidden: !offered, disabled: !offered,
                     data: workflow_data(workflow)) { workflow.name }
            end
          end
        end
      end

      def workflow_data(workflow)
        start = entry_statuses[workflow.id]
        { organisation_id: workflow.organisation_id, status: start&.label, colour: start&.colour,
          project_ids: workflow.project_workflows.map(&:project_id).join(' ') }
      end

      def render_foot
        div(class: :@foot) do
          p(class: :@start, aria: { live: 'polite' }) do
            start = entry_statuses[starting_workflow&.id]
            span(class: :@dot, data: { target: 'dot', colour: start&.colour },
                 aria: { hidden: 'true' })
            span do
              plain "#{t('starts_in')} "
              strong(data: { target: 'status' }) { start&.label }
            end
          end
          label do
            input(type: 'checkbox', name: 'another', value: '1', checked: params[:another].present?)
            plain t('another')
          end
          button(type: 'submit', data: { target: 'submit' }) { t('create') }
        end
      end

      def render_places
        return places.each { render_place(it) } if @parent

        places.group_by(&:organisation).each do |organisation, within|
          optgroup(label: organisation.name) { within.each { render_place(it) } }
        end
      end

      def render_place(place)
        organisation = place.organisation
        project = place.project
        name = project&.name
        name ||= @parent ? t('no_project') : t('no_project_in', organisation: organisation.name)
        option(value: @parent ? project&.id : "#{organisation.id}:#{project&.id}",
               selected: place == self.place,
               data: { organisation_id: organisation.id, project_id: project&.id,
                       workflow_id: place.default_workflow_id }) { name }
      end

      # A select dressed as a pill, named by a label only a screen reader needs: what it holds says
      # what it is.
      def pill(id, label, **, &)
        span(class: :@pill, **) do
          label(for: id, class: :@visually_hidden) { label }
          yield
        end
      end

      def organisations
        @organisations ||= begin
          offered = Current.user.organisations
          offered = offered.where(id: @parent.organisation_id) if @parent
          offered = offered.includes(:members, :default_workflow, projects: :project_workflows)
          offered.sort_by { [it.personal ? 0 : 1, it.name] }
        end
      end

      def places
        @places ||= organisations.flat_map do |organisation|
          projects = organisation.projects.sort_by(&:name)
          [*projects, nil].map { |project| Place.new(organisation:, project:) }
        end
      end

      # Its project may have been deleted while the form was open, or its organisation may not be
      # one of the viewer's, which the errors say.
      def place
        @place ||= begin
          within = places.select { it.organisation.id == @card.organisation_id }
          within.find { it.project&.id == @card.project_id } || within.last || places.first
        end
      end

      def workflows
        @workflows ||= ::Workflow.active.where(organisation_id: organisations.map(&:id))
                                 .includes(:project_workflows).order(:name).to_a
      end

      def default_workflow = workflows.find { it.id == place.default_workflow_id }

      def starting_workflow
        workflows.find { it.id == @card.starting_workflow_id && offered?(it) } || default_workflow
      end

      # Whether the place offers this workflow beside its default (ADR 0004).
      def offered?(workflow)
        return false if workflow.id == place.default_workflow_id
        return place.workflow_ids.include?(workflow.id) if place.project

        workflow.organisation_id == place.organisation.id
      end

      # Where a new card starts on each workflow (Workflow#entry_status), in one query.
      def entry_statuses
        @entry_statuses ||= ::Status.active.where(workflow_id: workflows.map(&:id)).in_board_order
                                    .includes(:stage).group_by(&:workflow_id)
                                    .transform_values(&:first)
      end
  end
end
