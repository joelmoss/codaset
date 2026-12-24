# frozen_string_literal: true

# "Related to" links. Either card can be the one in the path.
module Api::V1::CardRelations
  def related
    card = Card.visible_to(Current.user).find(params[:id])
    links = CardRelation.of(card.id)
    cards = Card.where(id: links.select(:first_id)).or(Card.where(id: links.select(:second_id)))
    render_cards(cards.where.not(id: card.id).with_current_status, by: nil, direction: :asc)
  end

  def add_related
    mutate('AddRelated') do |card, body|
      change_related(Card::AddRelated, card, body.fetch('related_id'))
    end
  end

  def remove_related
    mutate('RemoveRelated') do |card, _|
      change_related(Card::RemoveRelated, card, request.path_parameters.fetch(:related_id))
    end
  end

  private

    def change_related(command, card, id)
      raise ActiveRecord::RecordNotFound if !Api::V1::CardFilters::UUID.match?(id)

      related = Card.visible_to(Current.user).find(id.downcase)
      action_result(card, command.call(card:, actor: Current.user, related:))
    end
end
