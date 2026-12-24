# frozen_string_literal: true

class Api::V1::CardsController < Api::V1::BaseController
  include Api::V1::Mutations
  include Api::V1::CardActions
  include Api::V1::CardChildren
  include Api::V1::CardComments
  include Api::V1::CardDependencies
  include Api::V1::CardRelations
  include Api::V1::NextChild

  def index
    render_cards(Api::V1::CardFilters.new(request.query_parameters, Current.user).cards)
  rescue Api::V1::CardFilters::Invalid => e
    render_error(:unprocessable_content, 'invalid_filter', e.message)
  end

  def show
    card = Card.visible_to(Current.user).with_current_status.find(params[:id])
    render json: { dataset_id: dataset.id, data: card_detail(card) }
  end

  def create
    mutate('CreateCard', status: :created) do |organisation, body|
      project = organisation.projects.find(body['project_id']) if body['project_id']
      assignee = organisation.members.find(body['assignee_id']) if body['assignee_id']
      card = Card.create!(body.slice('title', 'description', 'type').merge(
                            organisation:, project:, assignee:, creator: Current.user,
                            starting_workflow_id: body['workflow_id']
                          ))
      mutation_result(card_detail(card), warnings: card.placement_warnings)
    end
  end

  def update
    mutate('EditCard') do |card, body|
      result = Card::Edit.call(card:, actor: Current.user,
                               originals: body.fetch('originals').symbolize_keys,
                               **body.fetch('changes').symbolize_keys)
      check_command!(result)
      mutation_result(card_detail(card))
    end
  end

  def assign
    mutate('AssignCard') do |card, body|
      assignee = card.organisation.members.find(body['assignee_id']) if body['assignee_id']
      result = Card::Assign.call(card:, actor: Current.user, assignee:,
                                 original_assignee_id: body.fetch('original_assignee_id'))
      check_command!(result)
      mutation_result(card_detail(card))
    end
  end

  def resolve
    ref = params[:ref]
    if !ref.is_a?(String) || ref.blank?
      return render_error(:unprocessable_content, 'invalid_reference', 'Supply a card reference.')
    end

    cards = Card.visible_to(Current.user)
    candidates = if Api::V1::CardFilters::UUID.match?(ref)
                   cards.where(id: ref)
                 else
                   cards.where(id: CardNumber.matching(ref).select(:card_id))
                        .or(cards.where(id: CardSource.matching_reference(ref, exact: true)
                                                      .select(:card_id)))
                 end
    raise ActiveRecord::RecordNotFound if !candidates.exists?

    render_cards(candidates.with_current_status)
  end

  def comments
    card = Card.visible_to(Current.user).find(params[:id])
    render_page(card.comments.preload(:author), by: :created_at) { comment_detail(it) }
  end

  def activity
    card = Card.visible_to(Current.user).find(params[:id])
    moves = card.transitions.preload(status: :stage)
    render_rows(moves, card.events, by: :created_at, direction: :desc) do |rows|
      actors = User.where(id: rows.map { actor_id(it) }).index_by(&:id)
      rows.map { activity_entry(it, card, actors[actor_id(it)]) }
    end
  end

  private

    def invalid_query_code
      { 'index' => 'invalid_filter', 'resolve' => 'invalid_reference' }
        .fetch(action_name) { super }
    end

    def actor_id(row)
      row.is_a?(CardEvent) ? row.actor_id : row.metadata['actor_id']
    end

    def activity_entry(row, card, actor)
      data = { id: row.id, created_at: row.created_at, actor: actor && person(actor),
               client: row.client }
      if row.is_a?(CardEvent)
        details = row.details.slice('comment_id', 'outcome_id', 'outcome_name', 'on_arrival',
                                    'from_project_id', 'from_project_name', 'to_project_id',
                                    'to_project_name', 'other_card_id', 'other_card_title',
                                    'former_parent_id', 'former_parent_title')
        return data.merge(details).merge(action: row.action, undo: row.undo?)
      end

      initial = row.sort_key == 1
      if initial && card.source
        return data.merge(action: 'import', provider: card.source.provider, actor: nil,
                          status_id: row.to_state,
                          status: card.source.initial_status || row.status&.label,
                          created_at: card.source.dataset.imported_at, undo: false)
      end

      data.merge(action: initial ? 'create' : 'move', status_id: row.to_state,
                 status: row.status&.label, undo: row.metadata.key?('undo_of'))
    end

    def comment_detail(comment)
      editable = comment.persisted? && comment.author_id == Current.user.id &&
                 api_scopes.include?('comments:write')
      comment.slice(:id, :card_id, :body, :created_at, :updated_at, :edited_at)
             .merge(author: person(comment.author), editable:)
    end

    def render_cards(cards, by: :activity_at, direction: :desc)
      records = cards.select('statuses.workflow_id AS workflow_id')
                     .with_number.preload(:source, :organisation, :assignee,
                                          parent: %i[project current_number])
      render_rows(records, by:, direction:) do |rows|
        Card.count_open_blockers(rows).map { summary(it) }
      end
    end

    def summary(card)
      data = card.slice(:id, :title, :type, :organisation_id, :project_id, :creator_id,
                        :assignee_id, :activity_at, :parent_id)
      data.merge(
        number: card.number, organisation: card.organisation.name, project: card.project&.name,
        # Enough to recognise it by. Its own detail has the whole title.
        parent: card.parent&.title&.truncate(200), parent_number: card.parent&.number,
        open_blocker_count: card.open_blocker_count,
        workflow_id: card[:workflow_id] || card.workflow.id,
        status_id: card.current_state, status: card.status_label, category: card.status_category,
        assignee: card.assignee && person(card.assignee), closed: card.closed?,
        reference: card.source&.reference, source_url: card.source&.url, url: card_url(card)
      )
    end

    def card_detail(card)
      source = card.source
      summary(card).merge(
        description: card.description, history_seq: card.history_seq, creator: person(card.creator),
        workflow: card.workflow.name, outcome_id: card.outcome_id, outcome: card.outcome&.name,
        closed_by: card.closed_by && person(card.closed_by), closed_at: card.known_closed_at,
        created_at: card.created_at, updated_at: card.updated_at,
        source: source&.slice(:provider, :scope, :external_id, :source_created_at,
                              :source_updated_at, :source_closed_at),
        comment_count: card.comments.count, **child_progress(card), **blocker_counts(card),
        blocked_card_count: card.blocked_cards.count,
        related_count: CardRelation.of(card.id).count,
        actions: available_actions(card)
      )
    end

    # In one query, so that the two always describe the same children.
    def child_progress(card)
      counts = card.children.pick(Arel.sql('COUNT(*)'), Arel.sql('COUNT(closed_at)'))
      %i[child_count closed_child_count].zip(counts).to_h
    end

    def blocker_counts(card)
      open = 'COUNT(*) FILTER (WHERE cards.closed_at IS NULL)'
      counts = card.blockers.pick(Arel.sql('COUNT(*)'), Arel.sql(open))
      %i[blocker_count open_blocker_count].zip(counts).to_h
    end

    def available_actions(card)
      return [] if api_scopes.exclude?('cards:write')

      panel = Card::Actions.new(card, actor: Current.user)
      [panel.primary, *panel.pauses, panel.closure, *panel.moves].compact.map do |action|
        refusal = action.refusal
        warnings = warning_details(Array(action.result&.warnings))
        { verb: action.verb, status_id: action.status&.id, status: action.status&.label,
          current: action.current?, allowed: action.allowed? && !action.current?, warnings:,
          needs_confirmation: panel.needs_confirmation?(action),
          refusal: refusal && { code: refusal.reason, message: refusal.message } }
      end
    end
end
