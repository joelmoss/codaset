# frozen_string_literal: true

require 'test_helper'

# Every form field on every page has a `name` or an `id`.
#
# It is good practice anyway, but live sync depends on it: the morph (Morphlex, with
# `preserveChanges`) recognises a field by its `name` or `id`, and replaces one with neither
# whenever its markup changes — taking whatever the user typed with it. See
# app/components/sync/runtime/morph.js.
#
# Driven by the route table, so a new page is checked without anyone remembering to add it: every
# GET route must be either visited below or skipped with a reason, or the coverage test fails.
class FormFieldsNamedTest < ActionDispatch::IntegrationTest
  # Inputs that are buttons hold nothing the user typed, so a morph has nothing to lose.
  BUTTON_TYPES = %w[submit reset button image].freeze

  # Route spec => why it is not visited.
  SKIPPED = {
    '/up' => 'health check, no HTML',
    '/session/verify/:token' => 'magic link: signs in and redirects, renders nothing',
    '/workroom/docs/images/*path' => 'serves an image',
    '/workroom/docs/llms.txt' => 'plain text',
    '/workroom/docs/search.json' => 'JSON',
    '/workroom/download' => 'redirects to a release download'
  }.freeze

  # Route spec => the pages that cover it, built from records made in setup.
  def visited
    org = "/organisations/#{organisations(:acme).id}"
    project = "#{org}/projects/#{@project.id}"
    {
      '/' => ['/'],
      '/cards' => ['/cards', "/cards?project_id=#{@project.id}"],
      '/cards/new' => ['/cards/new'],
      '/cards/:id' => ["/cards/#{@card.id}"],
      '/cards/:id/edit' => ["/cards/#{@card.id}/edit"],
      '/organisations' => ['/organisations'],
      '/organisations/new' => ['/organisations/new'],
      '/organisations/:id' => [org],
      '/organisations/:id/edit' => ["#{org}/edit"],
      '/organisations/:organisation_id/projects/new' => ["#{org}/projects/new"],
      '/organisations/:organisation_id/projects/:id' => [project],
      '/organisations/:organisation_id/projects/:id/edit' => ["#{project}/edit"],
      '/organisations/:organisation_id/projects/:project_id/pipelines' => ["#{project}/pipelines"],
      '/organisations/:organisation_id/projects/:project_id/pipelines/new' =>
        ["#{project}/pipelines/new"],
      '/organisations/:organisation_id/projects/:project_id/pipelines/:id/edit' =>
        ["#{project}/pipelines/#{@project.pipelines.first.id}/edit"],
      '/workroom' => ['/workroom'],
      '/workroom/docs' => ['/workroom/docs'],
      '/workroom/docs/*page' => ['/workroom/docs/guides/first'],
      # Signed out: visited by their own test below.
      '/session/new' => [],
      '/session/verify' => []
    }
  end

  setup do
    @docs_path = ENV.fetch('WORKROOM_DOCS_PATH', nil)
    ENV['WORKROOM_DOCS_PATH'] = Rails.root.join('test/support/workroom_docs').to_s

    @project = Project.create!(name: 'Named fields', organisation: organisations(:acme))
    @card = Card.create!(title: 'Check the fields', type: :feature, creator: users(:one),
                         organisation: organisations(:acme), project: @project)
  end

  teardown { ENV['WORKROOM_DOCS_PATH'] = @docs_path }

  test 'every GET route is either visited or skipped with a reason' do
    unaccounted = page_routes - visited.keys - SKIPPED.keys

    assert_empty unaccounted, <<~MSG
      These GET routes are not checked for unnamed form fields. Add each to `visited` with a
      concrete path, or to SKIPPED with the reason it renders no form.
    MSG
  end

  test 'every field on every signed-in page has a name or an id' do
    sign_in_as(users(:one))

    visited.values.flatten.each do |path|
      get path

      assert_response :success, "#{path} did not render, so its fields went unchecked"
      assert_fields_named(path)
    end
  end

  test 'every field on the sign-in pages has a name or an id' do
    get '/session/new'

    assert_response :success
    assert_fields_named('/session/new')

    post '/one_time_passcodes', params: { email_address: users(:one).email_address }
    get '/session/verify'

    assert_response :success
    assert_fields_named('/session/verify')
  end

  private

    def assert_fields_named(path)
      unnamed = response.parsed_body.css('input, select, textarea').reject do |field|
        BUTTON_TYPES.include?(field['type'].to_s.downcase) ||
          field['name'].present? || field['id'].present?
      end

      assert_empty unnamed.map(&:to_html), "#{path} has form fields with neither a name nor an id"
    end

    def page_routes
      Rails.application.routes.routes.filter_map do |route|
        next if route.verb.to_s.exclude?('GET')

        spec = route.path.spec.to_s.delete_suffix('(.:format)')
        spec if !spec.start_with?('/rails/', '/cable', '/sidekiq', '/letter_thief')
      end.uniq
    end
end
