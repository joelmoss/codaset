# frozen_string_literal: true

# The filters the boards, the Overview and the dashboard offer beside their own: "Hide child cards"
# as `?children=hidden`, and `?blocked=yes` or `no` for the cards waiting for another or not. They
# are in the URL with the page's other filters, so a link or a reload keeps them.
module ControllerConcerns::CardFilters
  BLOCKED = %w[yes no].freeze

  private

    # What a link adds to keep the choices, and nothing for the ones not made.
    def card_filters
      { children: params[:children].presence_in(%w[hidden]),
        blocked: params[:blocked].presence_in(BLOCKED) }.compact
    end

    def filtered(cards) = cards.with_filters(**card_filters)
end
