# frozen_string_literal: true

module Views
  # What each OAuth scope lets an app do, in the user's words, for the consent screen and the
  # connected apps page. A scope this app does not know is shown by its name rather than hidden.
  module Oauth::Scopes
    DESCRIPTIONS = {
      'read' => 'See your organisations, projects, workflows, cards and comments',
      'cards:write' => 'Create cards, and change or move cards',
      'comments:write' => 'Comment on cards'
    }.freeze

    def self.describe(scope) = DESCRIPTIONS.fetch(scope, scope)
  end
end
