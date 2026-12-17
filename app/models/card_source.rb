# frozen_string_literal: true

class CardSource < ApplicationRecord
  belongs_to :dataset
  belongs_to :card, inverse_of: :source
  belongs_to :source_closed_by, class_name: 'User', optional: true, inverse_of: false

  def reference = provider == 'github' ? "#{scope}##{external_id}" : "sc-#{external_id}"
  def provider_label = provider == 'github' ? 'GitHub' : 'Shortcut'

  # Match numbers as whole identifiers: #42 must not also find #420. A repository without its
  # owner can still identify several sources; callers intersect these with the viewer's cards.
  def self.matching_reference(text, exact: false)
    case text
    when /\A\d+\z/ then where(external_id: text)
    when /\Asc-(\d+)\z/i then where(provider: 'shortcut', external_id: Regexp.last_match(1))
    when /\A([^#\s]*)#(\d+)\z/
      repo, number = Regexp.last_match.captures
      github = where(provider: 'github', external_id: number)
      return github if repo.empty?

      scope = sanitize_sql_like(repo)
      github.where('scope ILIKE ?', repo.include?('/') ? scope : "%/#{scope}")
    else
      exact || text.start_with?('https://') ? where(url: text) : none
    end
  end
end
