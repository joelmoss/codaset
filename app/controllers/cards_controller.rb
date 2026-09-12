# frozen_string_literal: true

class CardsController < ApplicationController
  include ControllerConcerns::Crud
  include ControllerConcerns::SyncFragment

  syncs :index, :show

  # Workflow phases shown as Kanban boards, in pipeline order. Each combines with LANES to form the
  # column states, e.g. "deploy:staging" + "todo" => "deploy:staging:todo".
  PHASES = %w[plan dev qa deploy:staging deploy:production].freeze
  LANES  = %w[todo doing done].freeze
  PER_COLUMN_LIMIT = 50

  KanbanColumn = Data.define(:state, :cards, :total)

  def index
    @phase          = params[:phase].presence_in(PHASES) || 'dev'
    @kanban_columns = kanban_columns_for(@phase)
  end

  private

    # Expose the card's org and project so SiteHeader (which reads them as
    # controller variables) can render the matching selections.
    def set_resource
      super
      @organisation = @resource.organisation
      @project = @resource.project
    end

    def resource_for_new = collection.new(new_card_defaults)
    def resource_for_create = super.tap { it.creator = Current.user }

    # Seeds the new-card form from `?organisation_id=…&project_id=…`. The site header passes the
    # currently scoped org/project so a freshly opened form already targets them. We only honour
    # ids the user can actually pick, so a stale or hand-crafted query string can't slip a foreign
    # org or project into the form.
    def new_card_defaults
      defaults = {}

      org_id = params[:organisation_id].presence
      if org_id && Current.user.organisation_ids.include?(org_id)
        defaults[:organisation_id] = org_id

        project_id = params[:project_id].presence
        if project_id && ::Project.exists?(organisation_id: org_id, id: project_id)
          defaults[:project_id] = project_id
        end
      end

      defaults
    end

    def location_after_save = @resource

    # Builds one KanbanColumn per workflow lane (todo/doing/done) for the given phase.
    # Each column carries up to PER_COLUMN_LIMIT cards plus a total count for the badge.
    # The select aliases transitions.to_state as kanban_state to avoid the N+1 that
    # current_state would trigger via Stateful#current_transition.
    def kanban_columns_for(phase)
      LANES.map do |lane|
        state = "#{phase}:#{lane}"
        scope = collection.joins(:transitions)
                          .where(transitions: { most_recent: true, to_state: state })

        cards = scope.select('cards.*, transitions.to_state AS kanban_state')
                     .order(created_at: :desc)
                     .limit(PER_COLUMN_LIMIT)
                     .to_a

        total = cards.size < PER_COLUMN_LIMIT ? cards.size : scope.count

        KanbanColumn.new(state:, cards:, total:)
      end
    end

    def collection = Card.visible_to(Current.user)

    # The streams this page's content depends on, named without touching the database — read
    # before the rows, per ControllerConcerns::SyncFragment. The board is not project-scoped
    # (collection is visible_to), so it depends on every org the viewer belongs to plus their own
    # orphan stream; a card detail page depends only on that card.
    def sync_stream_names
      case action_name
      when 'index' then Sync::Streams.for_user(Current.user)
      when 'show' then [Sync::Streams.for_record(params[:id])]
      end
    end

    def creatable_params = params.expect card: writable_attrs
    def updatable_params = params.expect card: [*writable_attrs, :state]

    def writable_attrs = %i[title type description organisation_id project_id assignee_id]
end
