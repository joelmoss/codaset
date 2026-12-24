# frozen_string_literal: true

# For the pages under one card, `/cards/:card_id/…`: finds it among the cards the viewer can see,
# and its organisation and project, which the header shows as the card's own page does.
module ControllerConcerns::OnCard
  extend ActiveSupport::Concern

  included { before_action :set_card }

  private

    def set_card
      @card = Card.visible_to(Current.user).find(params[:card_id])
      @organisation = @card.organisation
      @project = @card.project
    end
end
