# frozen_string_literal: true

class CardsController < ApplicationController
  include ControllerConcerns::Crud
  include ControllerConcerns::FieldLevelWrites
  include ControllerConcerns::SyncFragment

  syncs :index, :show

  PER_COLUMN_LIMIT = 50

  KanbanColumn = Data.define(:lane, :cards, :total)

  # The board shows one project's workflow, because that is the only scope a set of pipelines
  # exists in. A pipeline is a row owned by a project and its name is editable, so a board keyed
  # on the name across projects would move cards between boards on a rename and merge two
  # projects' unrelated `review` pipelines into one column.
  #
  # Landing with no project picks up where the viewer left off, and only asks when it genuinely
  # cannot know — see `resolve_board_project`.
  def index
    @projects = selectable_projects
    @project = resolve_board_project
    return render_project_picker if @project.nil?

    session[:board_project_id] = @project.id
    @pipelines = @project.pipelines.active.in_order.to_a
    @pipeline  = resolve_board_pipeline
    @kanban_columns = @pipeline ? kanban_columns_for(@pipeline) : []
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

    if board_move?
      @resource.move_on_board(state: params.require(:card).permit(:state)[:state],
                              before_id: params[:before_card_id], after_id: params[:after_card_id])
    else
      save_resource_on_update
    end
    return head :unprocessable_content if @resource.errors.any?

    head :no_content
  end

  private

    def board_move? = params.key?(:before_card_id) || params.key?(:after_card_id)

    def sync_write? = request.headers.key?('X-Sync-Request')

    # Expose the card's org and project so SiteHeader (which reads them as
    # controller variables) can render the matching selections.
    def set_resource
      super
      @organisation = @resource.organisation
      @project = @resource.project
    end

    def resource_for_update
      return resource_for_edit if sync_write? && board_move?

      card = resource_for_edit
      @before_update = { position: card.position_label, closed: card.closed? }
      card.tap { it.assign_attributes updatable_params }
    end

    # A move, a close or a reopen says what happened, where the generic "Card was successfully
    # updated." told the viewer nothing they could not already guess. Responders keeps a notice
    # that is already set, so every other edit still falls through to the generic one.
    #
    # Not on a sync write: that answers 204 with no page to show it on, so the notice would sit
    # in the session and surface on whatever the viewer opens next.
    def save_resource_on_update(...)
      saved = super
      notice = saved && !sync_write? && update_notice
      flash[:notice] = notice if notice
      saved
    end

    def update_notice
      return if @before_update.nil?

      if @resource.closed? != @before_update[:closed]
        return t('flash.cards.reopened') if !@resource.closed?

        return t('flash.cards.closed', reason: @resource.closed_reason.humanize(capitalize: false))
      end

      position = @resource.position_label
      return if position == @before_update[:position]

      key = @resource.current_state == 'paused' ? 'paused' : 'moved'
      t("flash.cards.#{key}", position:)
    end

    def resource_for_new = collection.new(new_card_defaults)
    def resource_for_create = super.tap { it.creator = Current.user }

    # Seeds the new-card form from `?organisation_id=…&project_id=…`. The site header passes the
    # currently scoped org/project so a freshly opened form already targets them. We only honour
    # ids the user can actually pick, so a stale or hand-crafted query string can't slip a foreign
    # org or project into the form.
    #
    # Opens on the viewer's personal organisation rather than on nothing. Every card has an
    # organisation, and the form's select has no blank option, so "nothing" would silently mean
    # "whichever org sorts first" — somebody else's shared one, on a form that looks like a
    # private note.
    #
    # No safe navigation: every user owns a personal organisation from the moment they are
    # created. If that ever stops being true this should say so loudly rather than quietly hand
    # the form the wrong tenant, which is the exact failure the paragraph above describes.
    def new_card_defaults
      defaults = { organisation_id: Current.user.personal_organisation.id }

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

    # One column per lane, for one pipeline. Each carries up to PER_COLUMN_LIMIT cards plus a
    # total for the badge.
    #
    # Filtered on `pipeline_id`, not on a pipeline name: the row is the identity, so renaming a
    # pipeline relabels the board rather than emptying it.
    #
    # Closed cards are excluded. They keep a position so reopening can restore it, but they are
    # not work in progress and a board is a list of work in progress.
    def kanban_columns_for(pipeline)
      Card::BOARD_LANES.map do |lane|
        scope = board_scope.at(Card::Position.new(pipeline:, lane:))

        # `selecting_current_state` last, and only on the fetch: a relation carrying a custom
        # SELECT cannot be counted in SQL, and the total below counts this same scope.
        cards = scope.selecting_current_state.in_board_order.limit(PER_COLUMN_LIMIT).to_a

        total = cards.size < PER_COLUMN_LIMIT ? cards.size : scope.count

        KanbanColumn.new(lane:, cards:, total:)
      end
    end

    def collection = Card.visible_to(Current.user)

    # The board's scope: what the viewer can see, narrowed to the one project whose workflow is on
    # screen. Separate from `collection` because Crud uses that for every other action, and a
    # filter belonging to one view has no business narrowing `show` or `update`.
    def board_scope = collection.where(project_id: @project.id, closed_at: nil)

    # `?project_id=`, else the last board this session looked at, else the only project there is.
    # nil means "cannot tell" and the picker is rendered — never a silent pick, because landing on
    # somebody else's board and not noticing is worse than one extra click.
    #
    # Every candidate is resolved against `selectable_projects`, so a stale or hand-crafted id
    # falls through to the picker rather than leaking a project the viewer cannot see.
    # Memoised, and deliberately callable before the action body: `sync_stream_names` has to name
    # the project's stream *before* any data is read (see SyncFragment), and it cannot do that
    # without resolving the same project the board is about to render.
    def resolve_board_project
      return @resolve_board_project if defined?(@resolve_board_project)

      @resolve_board_project = find_selectable(params[:project_id]) ||
                               (selectable_projects.one? ? selectable_projects.first : nil) ||
                               find_selectable(session[:board_project_id])
    end

    def find_selectable(id) = id.presence && selectable_projects.find { it.id == id }

    # Which of the project's pipelines the board is showing. Defaults to the first by position.
    def resolve_board_pipeline
      id = params[:pipeline_id].presence
      (id && @pipelines.find { it.id == id }) || @pipelines.first
    end

    def render_project_picker = render_plex_view(action: 'choose_project')

    # Memoised: the picker renders this and `resolve_board_project` validates against it, and they
    # should not disagree or pay twice.
    def selectable_projects
      @selectable_projects ||=
        Project.where(organisation_id: Current.user.organisation_ids).order(:name).to_a
    end

    # The streams this page's content depends on, named without touching the database — read
    # before the rows, per ControllerConcerns::SyncFragment. The board depends on every org the
    # viewer belongs to, their personal one included; a card detail page depends only on that card.
    #
    # `?project_id=` does not add `project:<id>`. Filtering changes which cards are *displayed*, not
    # which writes can change them — a card joining or leaving the filtered project still arrives on
    # its organisation stream, because that is where card writes go. The project's own stream exists
    # for its NAME, and the only thing rendering that name here is the picker, which sits outside
    # <sync-stream> and is not morphed anyway.
    def sync_stream_names
      case action_name
      when 'index' then board_stream_names
      when 'show' then show_stream_names
      end
    end

    # The board's own streams, plus the scoped project's. The project stream carries pipeline
    # renames as well as its own — see Pipeline#sync_streams — and the board now renders pipeline
    # names as column headings, so a rename really does make this page stale.
    def board_stream_names
      names = Sync::Streams.for_user(Current.user)
      project = resolve_board_project
      project ? names + [Sync::Streams.for_project(project.id)] : names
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
    # `state` and `pipeline_id` are the two halves of a position, and `closed_reason` drives
    # close/reopen. None are on the card form — the show page's affordances own them — which is
    # why they are update-only and why `BASELINE_ATTRIBUTES` deliberately excludes them.
    def updatable_params
      baseline_filtered(params.expect(card: [*writable_attrs, :state, :pipeline_id,
                                             :closed_reason]))
    end

    def writable_attrs = ::Card::EDITABLE_ATTRIBUTES
end
