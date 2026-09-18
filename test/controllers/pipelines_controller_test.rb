# frozen_string_literal: true

require 'test_helper'

class PipelinesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @project = Project.create!(name: 'Apollo', organisation: organisations(:acme))
  end

  def acme = organisations(:acme)
  # Memoised: a rename test looks it up again afterwards, when 'dev' no longer exists.
  def dev = @dev ||= @project.pipelines.find_by!(name: 'dev')
  def index_path = organisation_project_pipelines_path(acme, @project)

  test 'index lists the project pipelines in order, with card counts' do
    card = Card.create!(title: 'A card', type: :bug, creator: users(:one),
                        organisation: acme, project: @project)
    card.update!(pipeline_id: dev.id, state: 'todo')

    get index_path

    assert_response :success
    assert_match 'plan', response.body
    assert_match 'deploy:production', response.body
    assert_match '1 card', response.body
  end

  test 'create adds a pipeline to the project' do
    assert_difference -> { @project.pipelines.count }, 1 do
      post index_path, params: { pipeline: { name: 'review', position: 3 } }
    end

    assert_redirected_to index_path
    assert_equal 'review', @project.pipelines.order(:created_at).last.name
  end

  test 'update renames a pipeline, and its cards follow the row' do
    card = Card.create!(title: 'A card', type: :bug, creator: users(:one),
                        organisation: acme, project: @project)
    card.update!(pipeline_id: dev.id, state: 'doing')

    patch organisation_project_pipeline_path(acme, @project, dev),
          params: { pipeline: { name: 'build', position: dev.position } }

    assert_redirected_to index_path
    assert_equal 'build', dev.reload.name
    assert_equal 'build', card.reload.pipeline.name, 'the card tracks the row, not the name'
  end

  test 'a blank name is rejected without persisting' do
    patch organisation_project_pipeline_path(acme, @project, dev),
          params: { pipeline: { name: '', position: 1 } }

    assert_response :unprocessable_entity
    assert_equal 'dev', dev.reload.name
  end

  # Deleting drains the cards to triage and archives the row. Nothing is destroyed: history rows
  # reference it, and destroying one would blank its name out of every timeline it appears in.
  test 'destroy drains the cards to triage and archives rather than deleting' do
    card = Card.create!(title: 'A card', type: :bug, creator: users(:one),
                        organisation: acme, project: @project)
    card.update!(pipeline_id: dev.id, state: 'doing')

    assert_no_difference -> { Pipeline.count } do
      delete organisation_project_pipeline_path(acme, @project, dev)
    end

    assert_redirected_to index_path
    assert_predicate dev.reload, :archived?
    assert_equal 'triage', card.reload.current_state
    assert_nil card.pipeline
  end

  # Every other test that reaches this page asserts a 404, so nothing covered it rendering. It is
  # the deepest of the three ConfirmDelete call sites — the only one passing a three-record chain
  # into `form_with` — and a break there would have reached the browser unnoticed.
  test 'edit renders the confirm-to-delete form' do
    get edit_organisation_project_pipeline_path(acme, @project, dev)

    assert_response :success
    assert_match 'confirm-delete', response.body
    assert_match dev.name, response.body
  end

  test 'an archived pipeline is gone from the index and cannot be edited' do
    delete organisation_project_pipeline_path(acme, @project, dev)

    get index_path
    assert_response :success
    assert_no_match(/>dev</, response.body)

    get edit_organisation_project_pipeline_path(acme, @project, dev)
    assert_response :not_found
  end

  # --- Tenancy -----------------------------------------------------------------------------------

  test 'a project in an organisation the viewer is not in is a 404' do
    theirs = Project.create!(name: 'Theirs', organisation: organisations(:globex))

    get organisation_project_pipelines_path(organisations(:globex), theirs)

    assert_response :not_found
  end

  test 'a pipeline belonging to another project is a 404' do
    other = Project.create!(name: 'Gemini', organisation: acme)

    get edit_organisation_project_pipeline_path(acme, @project, other.pipelines.first)

    assert_response :not_found
  end
end
