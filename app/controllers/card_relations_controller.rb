# frozen_string_literal: true

# "Related to" links, from either card's page.
class CardRelationsController < ApplicationController
  include ControllerConcerns::OnCard

  def new
    @candidates = Card::Candidates.new(@card, viewer: Current.user, query: params[:q])
  end

  def create
    again = new_card_relation_path(@card, q: params[:q].presence)
    related = Card.visible_to(Current.user).find_by(id: params[:other_id])
    if related.nil?
      return redirect_to again, status: :see_other,
                                alert: t('commands.refused.linked_card_missing')
    end

    answer(Card::AddRelated, related, 'related_added', refused_to: again)
  end

  def destroy
    related = CardRelation.of(@card.id).find_by(id: params[:id])&.other(@card)
    if related.nil?
      return redirect_to card_path(@card), status: :see_other, alert: t('flash.cards.related_gone')
    end

    answer(Card::RemoveRelated, related, 'related_removed')
  end

  private

    def answer(command, related, message, refused_to: card_path(@card))
      result = command.call(card: @card, actor: Current.user, related:)
      redirect_after_command(result, to: card_path(@card), refused_to:) do
        t(message, scope: 'flash.cards',
                   card: related.title.truncate(Card::Family::TITLE_IN_MESSAGE))
      end
    end
end
