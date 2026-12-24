# frozen_string_literal: true

# What blocks a card and what it blocks. A change names the blocked card in its path and the blocker
# by id, whichever of the two the caller started from.
module Api::V1::CardDependencies
  def blockers
    render_cards(visible_card.blockers.with_current_status, by: nil, direction: :asc)
  end

  def blocked_cards
    render_cards(visible_card.blocked_cards.with_current_status, by: nil, direction: :asc)
  end

  def add_blocker
    mutate('AddBlocker') do |card, body|
      blocker = Card.visible_to(Current.user).find(body.fetch('blocker_id'))
      action_result(card, Card::AddBlocker.call(card:, actor: Current.user, blocker:))
    end
  end

  def remove_blocker
    mutate('RemoveBlocker') do |card, _|
      id = request.path_parameters.fetch(:blocker_id).downcase
      raise ActiveRecord::RecordNotFound if !Api::V1::CardFilters::UUID.match?(id)

      blocker = Card.visible_to(Current.user).find(id)
      action_result(card, Card::RemoveBlocker.call(card:, actor: Current.user, blocker:))
    end
  end

  private

    def visible_card = Card.visible_to(Current.user).find(params[:id])
end
