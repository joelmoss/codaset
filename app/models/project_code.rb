# frozen_string_literal: true

# Every code a project has had, the CODA in CODA-12. A code stays its project's for good, even once
# the project has another or is deleted, so a card's number can never come to mean a different card
# (ADR 0006). That is why `project_id` may name a project that is no longer there.
class ProjectCode < ApplicationRecord
  FORMAT = /\A[A-Z][A-Z0-9]{1,5}\z/
  LONGEST = 6
  # An imported Shortcut story is already sc-123.
  RESERVED = %w[SC].freeze

  belongs_to :organisation

  # The initials of a name of several words, or the start of a single one, that nothing in the
  # organisation has used.
  def self.suggest(name, organisation:)
    words = I18n.transliterate(name.to_s).upcase.scan(/[A-Z0-9]+/)
    base = words.many? ? words.map(&:first).join : words.first.to_s.first(4)
    base = base.sub(/\A\d+/, '').first(LONGEST)
    base = 'PROJ' if base.size < 2
    taken = RESERVED + where(organisation:).pluck(:code)
    (1..).lazy.map { it == 1 ? base : "#{base.first(LONGEST - it.to_s.size)}#{it}" }
         .find { taken.exclude?(it) }
  end

  def self.free?(code, project:)
    RESERVED.exclude?(code) &&
      where(organisation_id: project.organisation_id, code:).where.not(project_id: project.id).none?
  end
end
