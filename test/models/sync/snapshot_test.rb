# frozen_string_literal: true

require 'test_helper'

class Sync::SnapshotTest < ActiveSupport::TestCase
  test 'reads the value from after the write' do
    snapshot = Sync::Snapshot.new(before: { 'project_id' => 'old' },
                                  after: { 'project_id' => 'new' })

    assert_equal 'new', snapshot[:project_id]
  end

  # Not an accident of which hash is checked first. A rename resolving to the *before* value would
  # bump the stream the record left and leave every page rendering its new name stale.
  test 'falls back to the value from before the write' do
    snapshot = Sync::Snapshot.new(before: { 'project_id' => 'old' }, after: { 'name' => 'x' })

    assert_equal 'old', snapshot[:project_id]
  end

  # `after` is nil on destroy — the whole reason the fallback exists.
  test 'reads the before snapshot when there is no after one' do
    snapshot = Sync::Snapshot.new(before: { 'id' => 'gone' }, after: nil)

    assert_equal 'gone', snapshot[:id]
  end

  # A snapshot built from `record.attributes` carries string keys; one built by hand in a test
  # carries symbols. Both readings are the same reading.
  test 'string and symbol keys read alike' do
    assert_equal 'x', Sync::Snapshot.new(before: {}, after: { 'id' => 'x' })[:id]
    assert_equal 'x', Sync::Snapshot.new(before: {}, after: { id: 'x' })[:id]
  end

  test 'a key in neither snapshot is nil' do
    assert_nil Sync::Snapshot.new(before: {}, after: {})[:id]
  end

  # The three overrides, against a snapshot that moved. Each must name where the record went, not
  # where it was — see the fallback-direction test above for what a reversal looks like.
  test 'the overrides name the stream from the after snapshot' do
    moved = ->(key) { Sync::Snapshot.new(before: { key => 'old' }, after: { key => 'new' }) }

    assert_equal [Sync::Streams.for_project('new')], Project.new.sync_streams(moved['id'])
    assert_equal [Sync::Streams.for_organisation('new')],
                 Organisation.new.sync_streams(moved['id'])
    assert_equal [Sync::Streams.for_project('new')],
                 Pipeline.new.sync_streams(moved['project_id'])
  end

  # A pipeline with no project has no project stream to bump, and must not name `project:`.
  test 'a pipeline with no project names no stream' do
    snapshot = Sync::Snapshot.new(before: { 'project_id' => nil }, after: { 'project_id' => nil })

    assert_empty Pipeline.new.sync_streams(snapshot)
  end
end
