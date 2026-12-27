# frozen_string_literal: true

# Building up a parent from its own page: `new` and `create` make a child (Card::CreateChild),
# `search` finds a card that already exists and `update` puts it here (Card::SetParent), and
# `reorder` changes its place among the children (Card::ReorderChild).
class CardChildrenController < ApplicationController
  include ControllerConcerns::OnCard

  # As its parent, or as the child just created when another was asked for.
  def new
    @child = Card.new(organisation: @card.organisation, project: @card.project, type: @card.type,
                      starting_workflow_id: @card.workflow&.id)
    return if params[:another].blank?

    @child.project = @card.organisation.projects.find_by(id: params[:project_id])
    @child.starting_workflow_id = params[:starting_workflow_id]
    @child.type = params[:type] if Card.types.key?(params[:type])
  end

  def create
    @child = Card.new(child_params)
    result = Card::CreateChild.call(card: @card, actor: Current.user, child: @child)
    return render_plex_view(action: 'new', status: :unprocessable_content) if result.refused?

    notice = [t('flash.cards.child_created', child: title(@child)), *result.warning_messages]
    redirect_to after_create, status: :see_other, notice: notice.join(' ')
  end

  def search
    @candidates = Card::Candidates.new(@card, viewer: Current.user, query: params[:q])
  end

  # The form says which parent the person saw the card under, so one moved meanwhile stays put.
  def update
    child = Card.visible_to(Current.user).find(params[:id])
    result = Card::SetParent.call(card: child, actor: Current.user, parent: @card,
                                  original_parent_id: params[:original_parent_id].presence)
    if result.refused?
      return redirect_to search_card_children_path(@card, q: params[:q].presence),
                         status: :see_other, alert: refusal(result, child)
    end

    redirect_after_command(result, to: card_path(@card), undo_card: child) do
      t('flash.cards.child_added', child: title(child))
    end
  end

  # The page's script sends the write itself and refetches, so it wants only a refusal's reason.
  def reorder
    result = Card::ReorderChild.call(card: @card, actor: Current.user, child_id: params[:id],
                                     before: params[:before_card_id].presence,
                                     after: params[:after_card_id].presence)
    if request.headers.key?('X-Sync-Request')
      return head :no_content if result.ok?

      return render plain: result.message, status: :unprocessable_content
    end

    redirect_to card_path(@card, anchor: 'children'), status: :see_other, alert: result.message
  end

  private

    def after_create
      return card_path(@card) if params[:another].blank?

      kept = child_params.slice(:project_id, :starting_workflow_id, :type).to_h
      new_card_child_path(@card, **kept.symbolize_keys, another: 1)
    end

    # Some reasons say "this card", which on this page would read as the parent.
    def refusal(result, child)
      t(result.reason, scope: 'cards.child.refused', child: title(child), default: result.message)
    end

    def title(card) = card.title.truncate(Card::Family::TITLE_IN_MESSAGE)

    # Not the organisation, which is the parent's, or an assignee, which a new child does not have.
    def child_params
      params.expect(card: %i[title type description project_id starting_workflow_id])
    end
end
