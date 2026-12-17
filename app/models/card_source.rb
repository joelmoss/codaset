# frozen_string_literal: true

class CardSource < ApplicationRecord
  belongs_to :dataset
  belongs_to :card, inverse_of: :source
  belongs_to :source_closed_by, class_name: 'User', optional: true, inverse_of: false

  def reference = provider == 'github' ? "#{scope}##{external_id}" : "sc-#{external_id}"
  def provider_label = provider == 'github' ? 'GitHub' : 'Shortcut'
end
