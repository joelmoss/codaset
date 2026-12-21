# frozen_string_literal: true

module Views
  # What each OAuth scope lets an app do, in the user's words, for the consent screen and the
  # connected apps page. A scope this app does not know is shown by its name rather than hidden.
  module Oauth::Scopes
    DESCRIPTIONS = {
      'read' => 'View your organisations, members, projects, workflows, cards and comments.',
      'cards:write' => 'Create, edit, assign, move and close cards.',
      'comments:write' => 'Post comments and edit or delete your own.'
    }.freeze

    def self.label(scopes)
      case scopes - ['read']
      when [] then 'Read only'
      when ['comments:write'] then 'Read and comment'
      when ['cards:write'] then 'Read and edit cards'
      else 'Read and write'
      end
    end

    def self.describe(scope) = DESCRIPTIONS.fetch(scope, scope)
  end
end
