# frozen_string_literal: true

class CardsController < ApplicationController
  include ControllerConcerns::Crud
  include ControllerConcerns::FieldLevelWrites
  include ControllerConcerns::SyncFragment
  include ControllerConcerns::CardCommandParams
  include ControllerConcerns::CardFilters

  syncs :index, :show, :edit

  before_action :set_command_resource, only: %i[move close reopen relocation relocate]

  PER_COLUMN_LIMIT = 50

  # `total` counts every open card in the status, because a card limit does. `hidden` of those are
  # left out by the viewer's filters.
  KanbanColumn = Data.define(:status, :cards, :total, :hidden) do
    def initialize(hidden: 0, **) = super
  end

  # A board shows one workflow's statuses (ADR 0004): for one project — `?project_id=` and
  # `?workflow_id=`, one of the workflows the project uses, its default when none is named — or
  # across every project in the organisation that uses it, `?workflow_id=…&across=organisation`.
  #
  # Landing with no project picks up where the viewer left off, and only asks when it genuinely
  # cannot know — see `resolve_board_project`. A workflow the project no longer uses (a refetch
  # after somebody removed it) falls back to the default rather than failing.
  def index
    @card_filters = card_filters
    return load_organisation_board if organisation_board?
    # A refetch of an organisation-wide board whose workflow was archived, or of a project board
    # whose project stopped using the workflow on screen, answers 404 like any other board that no
    # longer exists, rather than morphing another board's columns in under the old heading. A full
    # page load falls back to the project's default instead.
    return head(:not_found) if sync_fragment? && params[:across] == 'organisation'

    @projects = selectable_projects
    @project = resolve_board_project
    return head(:not_found) if sync_fragment? && !refetched_board_resolved?
    return render_project_picker if @project.nil?

    @organisation = @project.organisation
    # Opening a board remembers it. A live refetch of one left open in another tab does not.
    session[:board_project_id] = @project.id if !sync_fragment?
    @workflows = @project.workflows.active.order(:name).to_a
    @workflow = @workflows.find { it.id == params[:workflow_id] }
    return head(:not_found) if @workflow.nil? && sync_fragment? && params[:workflow_id].present?

    @workflow ||= @project.default_workflow
    @kanban_columns = kanban_columns_for(@workflow)
    @rules = Workflow::Rules.new(@workflow, actor: Current.user)
  end

  # Where the card could go: a project of its organisation (or none), one of the workflows that
  # project uses, and a status there, preselected — its own when the workflow is the card's, else
  # the one Workflow#status_matching picks by category. Changing the project or workflow
  # resubmits this page, so the preview is always the server's answer.
  def relocation
    @destination_projects = Project.where(organisation_id: @resource.organisation_id).order(:name)
    @destination = if params.key?(:project_id)
                     @destination_projects.find { it.id == params[:project_id] }
                   else
                     @resource.project
                   end
    @workflows = (@destination ? @destination.workflows : @resource.organisation.workflows)
                 .active.order(:name).to_a
    @workflow = @workflows.find { it.id == params[:workflow_id] } ||
                @workflows.find { it == @resource.workflow } ||
                @destination&.default_workflow || @workflows.first
    @statuses = @workflow.statuses.active.in_board_order.includes(:stage).to_a
    @preselected = @statuses.find { it.id == @resource.current_state } ||
                   @workflow.status_matching(@resource.status, live: @statuses)
  end

  # Moves the card to another project or workflow (Card::Relocate), after the relocation page
  # showed where it lands, and offers to put it back where it was (Card::Undo).
  #
  # Every action here offers the Undo its command answered (Card::UndoToken), built under the
  # command's locks: what the card was, and the history number the action left it at. Read after
  # the commit instead, it could name somebody else's change made since, and undo theirs.
  def relocate
    result = run_card_command('relocate', @resource)
    refused_to = relocation_card_path(@resource, project_id: params[:project_id].presence)

    respond_to_command(result, refused_to:) do |token|
      @resource.reload
      key = token.reopen ? 'relocated_and_closed' : 'relocated'
      [t("flash.cards.#{key}", status: @resource.status_label, outcome: @resource.outcome&.name),
       token]
    end
  end

  # Moves the card to a status (Card::Move), from the board's drop or the card panel's Advance,
  # Pause, Resume and Move to. The board sends a destination anchor too. A reorder within the
  # card's own status is not a move, so it offers no undo.
  def move
    result = run_card_command('move', @resource)

    respond_to_command(result) do |token|
      @resource.reload
      key = token&.reopen ? 'moved_and_closed' : 'moved'
      [t("flash.cards.#{key}", status: @resource.status_label, outcome: @resource.outcome&.name),
       token]
    end
  end

  def close
    result = run_card_command('close', @resource)
    respond_to_command(result) { [t('flash.cards.closed', outcome: @resource.outcome.name), it] }
  end

  def reopen
    result = run_card_command('reopen', @resource)
    respond_to_command(result) { [t('flash.cards.reopened'), it] }
  end

  # Runs the opposite of what the undo bar names (Card::Undo). Not itself undoable: the bar it
  # leaves behind is a plain notice. The bar may be on another page, such as the parent's a child
  # was just added to, and goes back there unless that card has gone too.
  def undo
    shown_on = collection.find_by(id: params[:shown_on]) if params[:shown_on].present?
    back = shown_on ? card_path(shown_on) : url_from(params[:return_to])
    @resource = collection.find_by(id: params[:id])
    if @resource.nil?
      return head :not_found if sync_write?

      return redirect_to back || root_path, status: :see_other,
                                            alert: t('commands.refused.undo_card_gone')
    end

    to = back || card_path(@resource)
    respond_to_command(run_card_command('undo', @resource), to:, refused_to: to) do
      t('flash.cards.undone')
    end
  end

  # Crud's create, plus whatever the card's placement warned of — a card limit passed
  # (Card#placement_warnings) — beside the notice, as a command's warnings are. The notice names the
  # card when it is not the page that follows. A saved card has been redirected already, so the
  # flash is for the next request, not `flash.now`.
  def create
    super
    return if !@resource.persisted?

    notice = flash[:notice]
    if params[:another].present?
      title = @resource.title.truncate(Card::Family::TITLE_IN_MESSAGE)
      notice = t('flash.cards.created', card: title)
    end
    warnings = @resource.placement_warnings.map do |key, interpolations|
      t(key, scope: 'commands.warnings', **interpolations)
    end
    flash[:notice] = [notice, *warnings].compact.join(' ') # rubocop:disable Rails/ActionControllerFlashBeforeRender
  end

  # The card form's edit, through Card::Edit: title, type, description and assignee, filtered to
  # the fields that actually changed (FieldLevelWrites). Project, status and closure are not
  # writable here at all — they have commands of their own (ADR 0003). Crud's `update` only
  # answers; nothing is written by assigning params to the card.
  #
  # A sync client refetches its own fragment off the broadcast, so it has no use for a response
  # body: 204, or a bare 422 it reverts on. Nothing is returned about stream heads — the client
  # adopts a head only from a rendered fragment, and learns the new one from the signal.
  def update
    return super if !sync_write?

    save_resource_on_update
    return head :unprocessable_content if @resource.errors.any?

    head :no_content
  end

  def destroy
    result = Card::Destroy.call(card: @resource, actor: Current.user,
                                title_digest: params[:title_digest].to_s,
                                children_digest: params[:children_digest],
                                unblocked_digest: params[:unblocked_digest])
    if result.refused?
      return redirect_to edit_card_path(@resource), alert: result.message, status: :see_other
    end

    respond_with @resource, location: collection_route
  end

  private

    def sync_write? = request.headers.key?('X-Sync-Request')

    def set_command_resource
      @resource = collection.find(params[:id])
    end

    # A command's answer, for whichever client asked. The block answers the message, or the
    # message and what Card::Undo needs to take it back, or nothing when there is nothing to say.
    #
    # A form gets the card page again, with an alert saying why not, or with what happened (and
    # any warning, such as a card limit passed) — shown with an Undo when the block named one. A
    # refusal goes to `refused_to` instead when the form lives elsewhere, as relocation's does.
    #
    # The board's sync write gets a 422 whose body is the reason, which it shows as it puts the
    # card back; else the undo bar itself, rendered bare for it to show outside its <sync-stream>
    # (there is no page to carry a flash), or 204 when there is nothing to undo.
    # One that needs confirming goes to the page that shows what there is to confirm. A person who
    # had already confirmed is told that it has changed since. The board opens the page itself.
    def respond_to_command(result, to: card_path(@resource), refused_to: to)
      confirmation = result.interpolations[:confirmation]
      return ask_to_confirm(result, confirmation) if confirmation

      if sync_write?
        return render plain: result.message, status: :unprocessable_content if result.refused?

        message, undo = yield(result.value)
        return head :no_content if undo.nil?

        return render_undo_bar(undo, message: [message, *result.warning_messages].join(' '))
      end

      if result.ok?
        message, undo = yield(result.value)
        message = [message, *result.warning_messages].join(' ')
        if undo
          flash[:undo] = undo.to_flash(message)
        else
          flash[:notice] = message
        end
        redirect_to to, status: :see_other
      else
        flash[:alert] = result.message
        redirect_to refused_to, status: :see_other
      end
    end

    def ask_to_confirm(result, confirmation)
      query = { **confirmation.query, return_to: url_from(params[:return_to]) }.compact
      page = card_confirmation_path(@resource, query)
      if sync_write?
        response.headers['X-Confirm-Page'] = page
        return render plain: result.message, status: :unprocessable_content
      end

      flash[:alert] = t('cards.confirmation.changed') if params[:confirmed].present?
      redirect_to page, status: :see_other
    end

    def render_undo_bar(token, message:)
      render Components::Card::UndoBar.new(card: @resource, token:, message:, remote: true),
             layout: false
    end

    # Expose the card's org and project so SiteHeader (which reads them as
    # controller variables) can render the matching selections.
    def set_resource
      super
      @organisation = @resource.organisation
      @project = @resource.project
    end

    # The card as it is; Card::Edit writes the form's fields.
    def resource_for_update = resource_for_edit

    # Crud's hook, answering whether the save went through. A card's organisation is fixed at
    # creation and no command writes it, so a form naming another one is refused, not ignored.
    def save_resource_on_update # rubocop:disable Naming/PredicateMethod
      if organisation_changed_by_form?
        @resource.errors.add(:organisation_id, :immutable)
        return false
      end

      fields = edit_params
      return true if Card::Edit.call(card: @resource, actor: Current.user, **fields).ok?

      # Card::Edit leaves the rest of the draft on the card, but assigns last. Back it goes for the
      # form to show, unless it is somebody no longer in the form's list, which would then show
      # nobody, and the retry would unassign the card.
      if fields.key?(:assignee)
        picked = fields[:assignee]
        listed = picked.nil? || @resource.organisation.members.exists?(id: picked)
        @resource.assignee_id = picked if listed
      end
      false
    end

    def organisation_changed_by_form?
      fields = baseline_filtered(params.expect(card: writable_attrs))
      fields.key?(:organisation_id) && fields[:organisation_id].to_s != @resource.organisation_id
    end

    def validate_resource_on_update
      @resource.assign_attributes(edit_params.except(:assignee))
      @resource.validate
    end

    def resource_for_new = collection.new(new_card_defaults)
    def resource_for_create = super.tap { it.creator = Current.user }

    # Seeds the new-card form from `?organisation_id=…&project_id=…`. The site header passes the
    # currently scoped org/project so a freshly opened form already targets them, and "Create
    # another" what the last card had (`location_after_save`). We only honour ids the user can
    # actually pick, so a stale or hand-crafted query string can't slip a foreign org, project or
    # person into the form. A workflow the place doesn't offer is left out by the form.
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

      defaults.merge(another_card_defaults(defaults[:organisation_id]))
    end

    def another_card_defaults(organisation_id)
      return {} if params[:another].blank?

      assignee_id = params[:assignee_id].presence
      member = assignee_id && OrganisationMembership.exists?(organisation_id:, user_id: assignee_id)
      { type: (params[:type] if Card.types.key?(params[:type])),
        assignee_id: (assignee_id if member),
        starting_workflow_id: params[:starting_workflow_id].presence }.compact
    end

    # The card, or the form again with everything but the words kept.
    def location_after_save
      return @resource if action_name != 'create' || params[:another].blank?

      new_card_path(another: 1, organisation_id: @resource.organisation_id,
                    project_id: @resource.project_id, type: @resource.type,
                    assignee_id: @resource.assignee_id,
                    starting_workflow_id: @resource.starting_workflow_id.presence)
    end

    # One column per live status of the workflow, in board order. Each carries up to
    # PER_COLUMN_LIMIT cards plus a total for the badge.
    #
    # Filtered on the status id, not its name: the row is the identity, so renaming a status
    # relabels the board rather than emptying it.
    #
    # Closed cards are excluded. They keep their status so reopening changes nothing, but they are
    # not work in progress and a board is a list of work in progress.
    def kanban_columns_for(workflow)
      columns = workflow.statuses.active.in_board_order.includes(:stage).map do |status|
        everything = board_scope.at_status(status)
        scope = filtered(everything)

        # `selecting_current_state` last, and only on the fetch: a relation carrying a custom
        # SELECT cannot be counted in SQL, and the total below counts this same scope.
        cards = scope.selecting_current_state.in_board_order
                     .with_number.includes(:parent, :assignee).limit(PER_COLUMN_LIMIT).to_a

        shown = cards.size < PER_COLUMN_LIMIT ? cards.size : scope.count

        # At least what is shown, if a card came or went between the two counts.
        total = card_filters.any? ? [everything.count, shown].max : shown

        KanbanColumn.new(status:, cards:, total:, hidden: total - shown)
      end
      Card.count_open_blockers(columns.flat_map(&:cards))
      columns
    end

    def collection = Card.visible_to(Current.user)

    # The board's scope: what the viewer can see, narrowed to the one project whose workflow is on
    # screen. Separate from `collection` because Crud uses that for every other action, and a
    # filter belonging to one view has no business narrowing `show` or `update`.
    #
    # The organisation-wide board narrows to the workflow's organisation instead: every card on
    # the workflow is in it, whatever its project, or none.
    def board_scope
      return collection.where(project_id: @project.id, closed_at: nil) if @project

      collection.where(organisation_id: @workflow.organisation_id, closed_at: nil)
    end

    def organisation_board? = params[:across] == 'organisation' && organisation_board_workflow

    # Memoised, and callable before the action body, like `resolve_board_project`.
    def organisation_board_workflow
      return @organisation_board_workflow if defined?(@organisation_board_workflow)

      @organisation_board_workflow =
        params[:workflow_id].presence &&
        Workflow.active.find_by(id: params[:workflow_id],
                                organisation_id: Current.user.organisation_ids)
    end

    # The projects using the organisation-wide board's workflow, which its switcher lists and its
    # cards name.
    def organisation_board_projects
      @organisation_board_projects ||=
        Project.joins(:project_workflows)
               .where(project_workflows: { workflow_id: organisation_board_workflow.id })
               .order(:name).to_a
    end

    def load_organisation_board
      @organisation_wide = true
      @workflow = organisation_board_workflow
      @organisation = @workflow.organisation
      @board_projects = organisation_board_projects
      @kanban_columns = kanban_columns_for(@workflow)
      @rules = Workflow::Rules.new(@workflow, actor: Current.user)
    end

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

    # A refetch is a rendered board asking for itself again, so only the board it asked for will
    # do. The picker is not a fragment the client can morph, and the full page's fallbacks would
    # hand a tab left open on a deleted project somebody else's board. Anything else is a 404,
    # which the <sync-stream> client shows as "gone".
    def refetched_board_resolved?
      return false if @project.nil?

      params[:project_id].blank? || @project.id == params[:project_id]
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
    # viewer belongs to, their personal one included; a card detail page depends on that card and
    # what its page renders around it (`show_stream_names`).
    #
    # `?project_id=` does not add `project:<id>`. Filtering changes which cards are *displayed*, not
    # which writes can change them — a card joining or leaving the filtered project still arrives on
    # its organisation stream, because that is where card writes go. The project's own stream exists
    # for its NAME, and the only thing rendering that name here is the picker, which sits outside
    # <sync-stream> and is not morphed anyway.
    def sync_stream_names
      case action_name
      when 'index' then board_stream_names
      when 'show', 'edit' then show_stream_names
      end
    end

    # The board's own streams, plus the scoped project's, whose name the board renders. Workflow
    # edits get a stream of their own when the editor arrives.
    #
    # The organisation-wide board names a project on every card, so it depends on each project
    # using its workflow. Sync::BoardChannel streams none of these `project:` heads — it takes no
    # parameters — so they only record what the render read: a rename reaches the board because
    # Project#sync_streams signals the organisation's board stream too, and a change to which
    # projects use the workflow signals it through Projects::Command.
    def board_stream_names
      names = Sync::Streams.for_user(Current.user)
      if organisation_board?
        return names + organisation_board_projects.map { Sync::Streams.for_project(it.id) }
      end

      project = resolve_board_project
      project ? names + [Sync::Streams.for_project(project.id)] : names
    end

    # The card, plus its organisation and project — the page renders both of their names, so a
    # rename of either makes it stale — and the occupancy of each status the panel may refuse for
    # being full (Sync::Streams.for_card_page_ids).
    #
    # Named before the card is loaded, per the head-before-data rule, which is why this reads the
    # four ids on their own rather than using @resource: at this point in the filter chain there
    # is no @resource yet. One extra `pick` per card page view, against a primary key, one
    # query for its children's projects and one for the workflow's blocking-limited statuses.
    #
    # A limit made blocking between that query and the head read leaves the page without that
    # status's stream until the next refetch for any other reason, or the reconcile — the edit's
    # own signal is already in the organisation head it read. The window is two queries wide.
    #
    # The window between reading these ids and reading the heads is harmless. A card that moves to
    # another project in that gap means we read the old project's head — but the card's own stream
    # bumped for that same move, so the client refetches and picks up the new set.
    def show_stream_names
      ids = collection.where(id: params[:id]).pick(:id, :organisation_id, :parent_id, :project_id)
      return [Sync::Streams.for_record(params[:id])] if ids.nil?

      Sync::Streams.for_card_page_ids(*ids)
    end

    # A new card may also name the workflow it starts on (ADR 0004); the model checks it is one its
    # project uses.
    def creatable_params
      params.expect(card: [*writable_attrs, :starting_workflow_id]).merge(place_params)
    end

    # The new card page asks where it goes as one choice, "organisation:project", with nothing after
    # the colon for no project. The model checks both, as it does when they are sent apart.
    def place_params
      return {} if params[:place].blank?

      organisation_id, project_id = params[:place].to_s.split(':', 2)
      { organisation_id:, project_id: project_id.presence }
    end

    # What Card::Edit writes, filtered against the values the form was rendered with, so
    # submitting an untouched field is not an instruction to write it. Without this, two people with
    # the same card open overwrite each other without touching the same field — see
    # ControllerConcerns::FieldLevelWrites.
    #
    # Without the project, which Card::Relocate writes from the relocation page, because a project
    # that does not use the card's workflow means picking one of its workflows and a status (ADR
    # 0004), and without the organisation, which is fixed at creation. Status and closure are not
    # permitted at all: Card::Move, Card::Close and Card::Reopen own them.
    def edit_params
      fields = baseline_filtered(params.expect(card: writable_attrs))
               .slice(:title, :type, :description, :assignee_id).to_h.symbolize_keys
      fields[:assignee] = fields.delete(:assignee_id).presence if fields.key?(:assignee_id)
      fields
    end

    def writable_attrs = ::Card::EDITABLE_ATTRIBUTES
end
