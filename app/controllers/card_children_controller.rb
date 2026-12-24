# frozen_string_literal: true

# Building up a parent from its own page: `new` and `create` make a child (Card::CreateChild),
# `search` finds a card that already exists and `update` puts it here (Card::SetParent).
class CardChildrenController < ApplicationController
  before_action :set_card

  def new
    @child = Card.new(organisation: @card.organisation, project: @card.project, type: @card.type,
                      starting_workflow_id: @card.workflow&.id)
  end

  def create
    @child = Card.new(child_params)
    result = Card::CreateChild.call(card: @card, actor: Current.user, child: @child)
    return render_plex_view(action: 'new', status: :unprocessable_content) if result.refused?

    notice = [t('flash.cards.child_created', child: title(@child)), *result.warning_messages]
    redirect_to card_path(@card), status: :see_other, notice: notice.join(' ')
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

    redirect_to card_path(@card), status: :see_other,
                                  notice: t('flash.cards.child_added', child: title(child))
  end

  private

    # Some reasons say "this card", which on this page would read as the parent.
    def refusal(result, child)
      t(result.reason, scope: 'cards.child.refused', child: title(child), default: result.message)
    end

    def title(card) = card.title.truncate(Card::Family::TITLE_IN_MESSAGE)

    # The header shows the card's organisation and project, as the card's own page does.
    def set_card
      @card = Card.visible_to(Current.user).find(params[:card_id])
      @organisation = @card.organisation
      @project = @card.project
    end

    # Not the organisation, which is the parent's, or an assignee, which a new child does not have.
    def child_params
      params.expect(card: %i[title type description project_id starting_workflow_id])
    end
end
