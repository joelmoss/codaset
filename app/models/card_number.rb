# frozen_string_literal: true

# A card's place in a project, the 12 in CODA-12 (ADR 0006). One row for each project the card has
# been in, `current` for the one it is in now, so an old number still finds it, and going back to a
# project gives back the number it had there. The row stays when its card or project is deleted, so
# the next place is always one more than the highest ever given.
class CardNumber < ApplicationRecord
  LATER = :assign_card_numbers_afterwards
  private_constant :LATER

  belongs_to :card, optional: true, inverse_of: false

  # Whatever number the text names, written as people do. Callers narrow it to cards the viewer can
  # see: another organisation can have the same code.
  def self.matching(text)
    code, place = text.strip.match(/\A([a-z][a-z0-9]*)-(\d{1,9})\z/i)&.captures
    return none if code.nil?

    where(place:, project_id: ProjectCode.where(code: code.upcase).select(:project_id))
  end

  # Gives the card its number in the project it is in now, or none. Creating or relocating a card
  # holds the project's lock (LockOrder), so two never want one place. A save outside a command has
  # no lock, and the unique index refuses the second.
  def self.assign!(card)
    return if ActiveSupport::IsolatedExecutionState[LATER]

    where(card_id: card.id, current: true).find_each { it.update!(current: false) }
    if card.project_id
      given = find_or_initialize_by(card_id: card.id, project_id: card.project_id)
      given.place ||= highest(card.project_id) + 1
      given.update!(current: true)
    end
    card.association(:current_number).reset
  end

  # For an import, which creates its cards source by source: they have no numbers until the block
  # ends, then all get theirs, oldest first.
  def self.assign_afterwards
    ActiveSupport::IsolatedExecutionState[LATER] = true
    yield.tap { number_the_rest! }
  ensure
    ActiveSupport::IsolatedExecutionState[LATER] = nil
  end

  def self.highest(project_id) = where(project_id:).maximum(:place).to_i
  private_class_method :highest

  def self.number_the_rest!
    connection.execute(<<~SQL.squish)
      INSERT INTO card_numbers (project_id, card_id, place, created_at, updated_at)
      SELECT project_id, id,
             (SELECT coalesce(max(place), 0) FROM card_numbers given
              WHERE given.project_id = cards.project_id)
               + row_number() OVER (PARTITION BY project_id ORDER BY created_at, id),
             now(), now()
      FROM cards
      WHERE project_id IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM card_numbers given WHERE given.card_id = cards.id)
    SQL
  end
  private_class_method :number_the_rest!
end
