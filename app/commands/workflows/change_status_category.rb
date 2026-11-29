# frozen_string_literal: true

module Workflows
  # A status's category can change while cards are in it (ADR 0004). It moves nothing; the result
  # carries a warning with the count so the editor can say what changed meaning. A status leaving
  # Done stops being final, since only a Done status can be.
  class ChangeStatusCategory < Command
    prop :status_id, String
    prop :category, String

    def self.editor_section = :status

    def perform
      status = find_status(@status_id)
      refuse!(:category_invalid) if !::Status.categories.key?(@category)

      count = Card.at_status(status).count
      warn!(:category_changed_with_cards, count:, status: status.name) if count.positive?

      record(status: status.name, from: ::Status.human_category(status.category),
             to: ::Status.human_category(@category))
      status.category = @category
      status.final = false if !status.done?
      save!(status)
    end
  end
end
