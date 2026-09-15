# frozen_string_literal: true

require 'test_helper'

class PipelineTest < ActiveSupport::TestCase
  def acme = organisations(:acme)
  def project = @project ||= Project.create!(name: 'Roadrunner', organisation: acme)

  def card_in(pipeline, lane: 'todo')
    card = Card.create!(title: 'A card', type: :bug, creator: users(:one),
                        organisation: acme, project: pipeline.project)
    card.update!(pipeline_id: pipeline.id, state: lane)
    card
  end

  # --- The system set ---------------------------------------------------------------------------

  test 'the system set is the default sequence, in order' do
    assert_equal Pipeline::DEFAULT_NAMES, Pipeline.system.in_order.map(&:name)
  end

  test 'a system pipeline cannot be edited' do
    system_dev = pipelines(:system_dev)
    system_dev.name = 'renamed'

    assert_not_predicate system_dev, :valid?
    assert system_dev.errors.added?(:base, :system_pipeline_immutable)
  end

  test 'a new project gets its own copy of the system set' do
    assert_equal Pipeline::DEFAULT_NAMES, project.pipelines.in_order.map(&:name)
    assert_not_includes project.pipelines.map(&:id), pipelines(:system_dev).id
  end

  # --- Scopes -----------------------------------------------------------------------------------

  test 'for_project falls back to the system set when there is no project' do
    assert_equal Pipeline.system.to_a, Pipeline.for_project(nil).to_a
    assert_equal project.pipelines.to_a, Pipeline.for_project(project.id).to_a
  end

  test 'active excludes archived' do
    dev = project.pipelines.find_by!(name: 'dev')
    dev.update!(archived_at: Time.current)

    assert_not_includes project.pipelines.active, dev
  end

  # --- Card counts ------------------------------------------------------------------------------

  test 'card_count counts only cards currently here, not those that passed through' do
    dev = project.pipelines.find_by!(name: 'dev')
    qa = project.pipelines.find_by!(name: 'qa')
    card = card_in(dev)

    assert_equal 1, dev.card_count

    card.update!(pipeline_id: qa.id, state: 'todo')

    assert_equal 0, dev.card_count, 'a card that left must not hold the pipeline open'
    assert_equal 1, qa.card_count
  end

  test 'card_counts_for answers for many pipelines in one query' do
    dev = project.pipelines.find_by!(name: 'dev')
    qa = project.pipelines.find_by!(name: 'qa')
    card_in(dev)
    card_in(dev)
    card_in(qa)

    counts = Pipeline.card_counts_for([dev.id, qa.id])

    assert_equal 2, counts[dev.id]
    assert_equal 1, counts[qa.id]
  end

  # --- Deleting ---------------------------------------------------------------------------------

  test 'drain_and_archive! empties the pipeline and archives it' do
    dev = project.pipelines.find_by!(name: 'dev')
    card = card_in(dev, lane: 'doing')

    dev.drain_and_archive!(actor: users(:one))

    assert_equal 'triage', card.reload.current_state
    assert_nil card.pipeline
    assert_predicate dev.reload, :archived?
    assert_equal 0, dev.card_count
  end

  # The graph refuses paused -> triage, and the closed guard refuses any move at all. Neither may
  # be able to pin a pipeline in place permanently, so the drain goes around both.
  test 'drain_and_archive! moves paused and closed cards too' do
    dev = project.pipelines.find_by!(name: 'dev')
    paused = card_in(dev, lane: 'doing')
    paused.update!(state: 'paused')
    closed = card_in(dev, lane: 'doing')
    closed.close!(reason: :duplicate, by: users(:one))

    dev.drain_and_archive!(actor: users(:one))

    assert_equal 'triage', paused.reload.current_state
    assert_equal 'triage', closed.reload.current_state
    assert_predicate closed, :closed?, 'draining must not reopen a closed card'
  end

  test 'a failure mid-drain rolls back, leaving nothing moved' do
    dev = project.pipelines.find_by!(name: 'dev')
    first = card_in(dev)
    second = card_in(dev)

    # Fail on the archive, after the cards have already moved. ActiveRecord::Rollback would be
    # swallowed by the transaction and prove nothing, so this raises for real.
    dev.define_singleton_method(:update!) { |*| raise IOError, 'boom' }

    assert_raises(IOError) { dev.drain_and_archive!(actor: users(:one)) }

    assert_equal dev.id, first.reload.pipeline&.id
    assert_equal dev.id, second.reload.pipeline&.id
    assert_not_predicate dev.reload, :archived?
  end

  # --- Names ------------------------------------------------------------------------------------

  test 'a name may be reused once the previous holder is archived' do
    dev = project.pipelines.find_by!(name: 'dev')
    dev.update!(archived_at: Time.current)

    replacement = project.pipelines.create!(name: 'dev', position: 99)

    assert_predicate replacement, :persisted?
  end

  test 'two live pipelines in one project cannot share a name' do
    duplicate = project.pipelines.build(name: 'dev', position: 99)

    assert_not_predicate duplicate, :valid?
  end

  test 'two projects may each have a dev' do
    other = Project.create!(name: 'Wile E', organisation: acme)

    assert_equal 1, project.pipelines.where(name: 'dev').count
    assert_equal 1, other.pipelines.where(name: 'dev').count
  end

  # --- Project destruction ----------------------------------------------------------------------

  test 'destroying a project drains its cards to triage before removing its pipelines' do
    dev = project.pipelines.find_by!(name: 'dev')
    card = card_in(dev, lane: 'doing')

    project.destroy!

    card.reload
    assert_nil card.project_id
    assert_equal 'triage', card.current_state
    assert_nil card.pipeline
  end
end
