# frozen_string_literal: true

# Points WorkroomDocs at the fixture docs in test/support/workroom_docs for each test, and puts back
# whatever WORKROOM_DOCS_PATH was before. Include it in any test that renders a docs page.
module WorkroomDocsTestHelper
  extend ActiveSupport::Concern

  included do
    setup do
      @workroom_docs_path = ENV.fetch('WORKROOM_DOCS_PATH', nil)
      ENV['WORKROOM_DOCS_PATH'] = Rails.root.join('test/support/workroom_docs').to_s
    end

    teardown { ENV['WORKROOM_DOCS_PATH'] = @workroom_docs_path }
  end
end
