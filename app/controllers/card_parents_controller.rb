# frozen_string_literal: true

# Choosing a card's parent, from its page: `edit` searches the cards it could go under, `update`
# puts it there and `destroy` takes it out, both through Card::SetParent. The form says which
# parent the person was looking at, so a parent somebody else has set meanwhile is not replaced.
class CardParentsController < ApplicationController
  RESULTS = 20
  CARD_ID = /\h{8}-\h{4}-\h{4}-\h{4}-\h{12}/

  before_action :set_card

  def edit
    @query = params[:q].to_s.strip
    @candidates = @card.children.exists? ? [] : candidates.limit(RESULTS + 1).to_a
    @more = @candidates.size > RESULTS
    @candidates = @candidates.first(RESULTS)
  end

  def update
    parent = Card.visible_to(Current.user).find_by(id: params[:parent_id])
    if parent.nil?
      return redirect_to edit_card_parent_path(@card), status: :see_other,
                                                       alert: t('commands.refused.parent_missing')
    end

    title = parent.title.truncate(Card::Family::TITLE_IN_MESSAGE)
    answer(change_parent(parent)) { t('flash.cards.parent_set', parent: title) }
  end

  def destroy
    answer(change_parent(nil)) { t('flash.cards.parent_removed') }
  end

  private

    def answer(result, &)
      redirect_after_command(result, to: card_path(@card),
                                     refused_to: edit_card_parent_path(@card), &)
    end

    def change_parent(parent)
      Card::SetParent.call(card: @card, actor: Current.user, parent:,
                           original_parent_id: params[:original_parent_id].presence)
    end

    # The header shows the card's organisation and project, as the card's own page does.
    def set_card
      @card = Card.visible_to(Current.user).find(params[:card_id])
      @organisation = @card.organisation
      @project = @card.project
    end

    # A card's link, or its id, finds that card alone, however many share its title.
    def candidates
      query = Card::DashboardQuery.new(user: Current.user, organisation_id: @card.organisation_id)
      id = @query[CARD_ID]
      cards = query.cards(view: 'recent', search: (@query if !id))
      cards = cards.where(id:) if id
      cards.where(parent_id: nil).where.not(id: [@card.id, @card.parent_id].compact)
           .with_current_status.preload(:project, :source, :assignee)
    end
end
