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
# page GET must be either visited below or skipped with a reason, or the coverage test fails.
class FormFieldsNamedTest < ActionDispatch::IntegrationTest
  # Inputs that are buttons hold nothing the user typed, so a morph has nothing to lose.
  BUTTON_TYPES = %w[submit reset button image].freeze

  # Route spec => why it is not visited.
  SKIPPED = {
    '/up' => 'health check, no HTML',
    '/.well-known/oauth-authorization-server' => 'OAuth server metadata, JSON',
    '/.well-known/oauth-protected-resource/mcp' => 'MCP resource metadata, JSON',
    '/.well-known/oauth-protected-resource' => 'MCP resource metadata, JSON',
    '/mcp' => 'MCP protocol endpoint, no HTML',
    '/organisations/:organisation_id/projects/suggested-code' => 'a code as plain text, no HTML',
    '/organisations/:organisation_id/projects/:id/overview' =>
      'redirects to the project page, renders no form',
    '/cli/install.sh' => 'redirects to the CLI installer on GitHub, renders no form',
    '/session/verify/link' => 'magic link: signs in and redirects, renders nothing'
  }.freeze

  # Visited signed out, by their own test below.
  SIGNED_OUT = %w[/session/new /session/verify].freeze

  # Route spec => the pages that cover it, built from records made in setup. Route helpers rather
  # than spelled-out paths, so a renamed route fails here by name instead of as a 404.
  def visited
    org = organisations(:acme)
    {
      '/' => [root_path],
      '/oauth/connections' => [oauth_connections_path],
      '/oauth/authorize' => [oauth_authorization_path(
        client_id: 'codaset-cli', response_type: 'code',
        redirect_uri: 'http://127.0.0.1:8282/callback',
        code_challenge_method: 'S256', code_challenge: 'a' * 43, scope: 'read'
      )],
      '/cards' => [cards_path, cards_path(project_id: @project.id),
                   cards_path(workflow_id: workflows(:acme_delivery).id, across: 'organisation')],
      '/cards/new' => [new_card_path],
      '/cards/:id' => [card_path(@card)],
      '/cards/:id/edit' => [edit_card_path(@card)],
      '/organisations' => [organisations_path],
      '/organisations/new' => [new_organisation_path],
      '/organisations/:id' => [organisation_path(org)],
      '/organisations/:id/edit' => [edit_organisation_path(org)],
      '/organisations/:id/edit/:section' =>
        %w[members workflows delete].map { settings_organisation_path(org, it) },
      '/organisations/:organisation_id/projects/new' => [new_organisation_project_path(org)],
      '/organisations/:organisation_id/projects/:id' => [organisation_project_path(org, @project)],
      '/organisations/:organisation_id/projects/:id/edit' =>
        [edit_organisation_project_path(org, @project)],
      '/organisations/:organisation_id/projects/:id/edit/:section' =>
        %w[workflows delete].map { settings_organisation_project_path(org, @project, it) },
      '/organisations/:organisation_id/projects/:project_id/workflows/:id/removal' =>
        [removal_organisation_project_workflow_path(org, @project, workflows(:acme_delivery))],
      '/cards/:id/relocation' => [relocation_card_path(@card)],
      '/cards/:card_id/confirmation' => [
        card_confirmation_path(@card, perform: 'close', outcome_id: outcomes(:acme_shipped).id)
      ],
      '/cards/:card_id/relations/new' => [new_card_relation_path(@card)],
      '/cards/:card_id/dependencies/new' => [new_card_dependency_path(@card, as: 'blocks')],
      '/cards/:card_id/parent/edit' => [edit_card_parent_path(@card)],
      '/cards/:card_id/children/new' => [new_card_child_path(@card)],
      '/cards/:card_id/children/search' => [search_card_children_path(@card)],
      '/workflows/:workflow_id/archive/new' =>
        [new_workflow_archive_path(workflows(:acme_delivery))],
      '/workflows' => [workflows_path],
      '/workflows/:workflow_id/update' => [workflow_update_path(linked_copy_with_update)],
      '/linked_copies/new' => [new_linked_copy_path(organisation_id: org.id)],
      '/workflows/:id' => [workflow_path(workflows(:acme_delivery))]
    }
  end

  # A linked copy in Acme of user one's personal workflow, whose source has changed since.
  def linked_copy_with_update
    source = workflows(:personal_one_todo)
    Workflows::SetSharing.call(workflow: source, actor: users(:one), sharing: 'organisations')
    copy = Workflows::LinkCopy.call(workflow: source, organisation: organisations(:acme),
                                    actor: users(:one)).value
    Workflows::RenameWorkflow.call(workflow: source, actor: users(:one), name: 'Mine')
    copy
  end

  setup do
    @project = Project.create!(name: 'Named fields', organisation: organisations(:acme))
    @card = Card.create!(title: 'Check the fields', type: :feature, creator: users(:one),
                         organisation: organisations(:acme), project: @project)
  end

  test 'every page GET is either visited or skipped with a reason' do
    unaccounted = page_routes - visited.keys - SIGNED_OUT - SKIPPED.keys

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
    get new_session_path

    assert_response :success
    assert_fields_named(new_session_path)

    # The code form only renders once a code has been asked for.
    post one_time_passcodes_path, params: { email_address: users(:one).email_address }
    get verify_session_path

    assert_response :success
    assert_fields_named(verify_session_path)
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
        # JSON API responses have no form fields. API integration tests check them against OpenAPI.
        next if spec.start_with?('/api/') && route.defaults[:format] == :json

        spec if !spec.start_with?('/rails/', '/cable', '/sidekiq', '/letter_thief')
      end.uniq
    end
end
