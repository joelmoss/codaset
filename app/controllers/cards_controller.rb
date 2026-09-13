# frozen_string_literal: true

class CardsController < ApplicationController
  include ControllerConcerns::Crud
  include ControllerConcerns::FieldLevelWrites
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
    @project        = scoped_project
    @projects       = selectable_projects
    @kanban_columns = kanban_columns_for(@phase)
  end

  # A sync client refetches its own fragment off the broadcast, so it has no use for a response
  # body. Without this the drag PATCH answers 303 and the browser follows it, silently downloading
  # the entire cards#show page on every drop and throwing it away.
  #
  # The 422 loses only the re-rendered edit form, which this caller discards too — it reverts on
  # any non-ok status.
  #
  # Nothing is returned about stream heads. The client adopts a head only from a rendered fragment;
  # taking one from a write response is the same "holding an id newer than my own DOM" failure in
  # different clothing. It learns the new head the ordinary way, from the signal it is about to
  # receive.
  def update
    return super if !sync_write?

    save_resource_on_update
    return head :unprocessable_content if @resource.errors.any?

    head :no_content
  end

  private

    def sync_write? = request.headers.key?('X-Sync-Request')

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
        scope = board_scope.joins(:transitions)
                           .where(transitions: { most_recent: true, to_state: state })

        # The same alias `with_current_state` uses, so the board reads `current_state` like
        # everything else. This scope cannot use that scope — it needs an inner join filtered to
        # one state, which is the column doing double duty as both the filter and the value.
        cards = scope.select("cards.*, transitions.to_state AS #{Card::CURRENT_STATE_ALIAS}")
                     .order(created_at: :desc)
                     .limit(PER_COLUMN_LIMIT)
                     .to_a

        total = cards.size < PER_COLUMN_LIMIT ? cards.size : scope.count

        KanbanColumn.new(state:, cards:, total:)
      end
    end

    def collection = Card.visible_to(Current.user)

    # The board's scope: everything the viewer can see, optionally narrowed to one project.
    # Separate from `collection` because Crud uses that for every other action, and a filter that
    # belongs to one view has no business narrowing `show` or `update`.
    def board_scope
      return collection if @project.nil?

      collection.where(project_id: @project.id)
    end

    # Resolved against what the viewer can actually see rather than trusted from the query string.
    #
    # An unknown or forbidden id falls back to the whole board instead of 404ing. `project_id` is a
    # filter, and the honest answer to a filter that cannot be applied is everything — a deleted
    # project or a stale bookmark should not take someone's board away from them. The picker
    # renders "All projects" as current in that case, so the page still says what it is showing.
    def scoped_project
      id = params[:project_id].presence
      return nil if id.nil?

      selectable_projects.find { it.id == id }
    end

    # Memoised: the picker renders this and `scoped_project` validates against it, and they should
    # not disagree or pay twice.
    def selectable_projects
      @selectable_projects ||=
        Project.where(organisation_id: Current.user.organisation_ids).order(:name).to_a
    end

    # The streams this page's content depends on, named without touching the database — read
    # before the rows, per ControllerConcerns::SyncFragment. The board depends on every org the
    # viewer belongs to plus their own orphan stream; a card detail page depends only on that card.
    #
    # `?project_id=` does not add `project:<id>`. Filtering changes which cards are *displayed*, not
    # which writes can change them — a card joining or leaving the filtered project still arrives on
    # its organisation stream, because that is where card writes go. The project's own stream exists
    # for its NAME, and the only thing rendering that name here is the picker, which sits outside
    # <sync-stream> and is not morphed anyway.
    def sync_stream_names
      case action_name
      when 'index' then Sync::Streams.for_user(Current.user)
      when 'show' then show_stream_names
      end
    end

    # The card, plus its organisation and project — the page renders both of their names, so a
    # rename of either makes it stale.
    #
    # Named before the card is loaded, per the head-before-data rule, which is why this reads the
    # three ids on their own rather than using @resource: at this point in the filter chain there
    # is no @resource yet. One extra `pick` per card page view, against a primary key.
    #
    # The window between reading these ids and reading the heads is harmless. A card that moves to
    # another project in that gap means we read the old project's head — but the card's own stream
    # bumped for that same move, so the client refetches and picks up the new set.
    def show_stream_names
      ids = collection.where(id: params[:id]).pick(:id, :organisation_id, :project_id)
      return [Sync::Streams.for_record(params[:id])] if ids.nil?

      Sync::Streams.for_card_page_ids(*ids)
    end

    def creatable_params = params.expect card: writable_attrs
    # Filtered against the values the form was rendered with, so submitting an untouched field is
    # not an instruction to write it. Without this, two people with the same card open overwrite
    # each other without touching the same field — see ControllerConcerns::FieldLevelWrites.
    def updatable_params = baseline_filtered(params.expect(card: [*writable_attrs, :state]))

    def writable_attrs = %i[title type description organisation_id project_id assignee_id]
end
