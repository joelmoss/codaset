# frozen_string_literal: true

require 'test_helper'

class WorkroomDocsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @docs_path = ENV.fetch('WORKROOM_DOCS_PATH', nil)
    ENV['WORKROOM_DOCS_PATH'] = Rails.root.join('test/support/workroom_docs').to_s
  end

  teardown { ENV['WORKROOM_DOCS_PATH'] = @docs_path }

  test 'a page renders with its sidebar, table of contents and page actions' do
    get '/workroom/docs/guides/first'

    assert_response :success
    assert_select 'title', 'First guide · Workroom docs'
    assert_select 'meta[name="description"][content=?]',
                  'Every rule of the docs-site contract, once.'
    assert_select '.docs-sidebar a[aria-current="page"][href="/workroom/docs/guides/first"]'
    assert_select '.docs-toc a[href="#approve-scripts"]'
    assert_select 'a[href="/workroom/docs/guides/first.md"]', 'View as Markdown'
    assert_select 'a[rel="next"][href="/workroom/docs/guides/second"]'
    assert_select 'link[rel="alternate"][type="text/markdown"][href=?]',
                  '/workroom/docs/guides/first.md'
  end

  test 'the search field has a name and an id, like every form field' do
    get '/workroom/docs/guides/first'

    assert_select '.search-dialog input[type="search"][name="q"][id="docs-search-input"]'
  end

  test 'the docs need no sign-in' do
    get '/workroom/docs'

    assert_response :success
    assert_select 'h1', 'Fixture docs'
    assert_select '.cards'
  end

  test 'a Nightly page says so' do
    get '/workroom/docs/guides/second'

    assert_select 'h1 .nightly-badge', 'Nightly'
  end

  # The CSP has no 'unsafe-inline' for styles, so nothing on the page may carry a style attribute.
  test 'the page has no style attribute' do
    get '/workroom/docs/guides/first'

    assert_select '[style]', count: 0
  end

  test 'a page and the home page are also Markdown' do
    get '/workroom/docs/guides/first.md'

    assert_response :success
    assert_equal 'text/markdown', response.media_type
    assert response.body.start_with?("# First guide\n")

    get '/workroom/docs.md'

    assert response.body.start_with?("# Fixture docs\n")
  end

  test 'llms.txt and the search index' do
    get '/workroom/docs/llms.txt'

    assert_response :success
    assert_includes response.body, 'http://www.example.com/workroom/docs/guides/first.md'

    get '/workroom/docs/search.json'

    assert_response :success
    assert(response.parsed_body.any? { it['url'] == '/workroom/docs/guides/first#approve-scripts' })
  end

  test 'an image is served from the docs folder' do
    get '/workroom/docs/images/shot.png'

    assert_response :success
    assert_equal 'image/png', response.media_type
  end

  test 'anything outside the docs is not found' do
    get '/workroom/docs/guides/missing'

    assert_response :not_found

    get '/workroom/docs/images/..%2Fnav.yml'

    assert_response :not_found
  end

  test 'without the docs folder the docs are unavailable' do
    ENV['WORKROOM_DOCS_PATH'] = Rails.root.join('tmp/no-docs').to_s
    get '/workroom/docs'

    assert_response :service_unavailable
  end
end
