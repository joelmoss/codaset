# frozen_string_literal: true

require 'test_helper'

class Card::PositionTest < ActiveSupport::TestCase
  def dev = pipelines(:system_dev)

  test 'a pipeline and a lane pair up' do
    position = Card::Position.new(pipeline: dev, lane: 'doing')

    assert_equal dev, position.pipeline
    assert_equal 'doing', position.lane
    assert_equal dev.id, position.pipeline_id
    assert_not_predicate position, :triage?
  end

  test 'triage has no pipeline' do
    position = Card::Position.triage

    assert_nil position.pipeline
    assert_nil position.pipeline_id
    assert_equal 'triage', position.lane
    assert_predicate position, :triage?
  end

  # The pairing rule is the constructor's, so an incoherent Position cannot be built and handed on.
  # Both directions — each half implies the other.
  test 'a lane other than triage cannot be held without a pipeline' do
    error = assert_raises(Card::Position::Incoherent) do
      Card::Position.new(pipeline: nil, lane: 'doing')
    end

    assert_match(/doing/, error.message)
  end

  test 'triage cannot be held with a pipeline' do
    assert_raises(Card::Position::Incoherent) { Card::Position.new(pipeline: dev, lane: 'triage') }
  end

  test 'a lane is compared as a string, whichever way it arrives' do
    assert_equal 'doing', Card::Position.new(pipeline: dev, lane: :doing).lane
    assert_nothing_raised { Card::Position.new(pipeline: nil, lane: :triage) }
  end

  # The reason for Data rather than a plain class: callers compare positions instead of comparing
  # two loose locals and hoping they got the order right.
  test 'two positions naming the same place are equal and hash alike' do
    a = Card::Position.new(pipeline: dev, lane: 'doing')
    b = Card::Position.new(pipeline: dev, lane: 'doing')

    assert_equal a, b
    assert_equal a.hash, b.hash
    assert_equal 1, [a, b].uniq.size
  end

  test 'two triages are equal' do
    assert_equal Card::Position.triage, Card::Position.triage
  end

  test 'the same lane in a different pipeline is a different position' do
    assert_not_equal Card::Position.new(pipeline: dev, lane: 'doing'),
                     Card::Position.new(pipeline: pipelines(:system_plan), lane: 'doing')
  end

  test 'a position reads as its pipeline and lane' do
    assert_equal 'dev · doing', Card::Position.new(pipeline: dev, lane: 'doing').to_s
  end

  test 'triage reads as itself, with no separator' do
    assert_equal 'triage', Card::Position.triage.to_s
  end

  # The format takes a name rather than a record so one definition serves both callers: a card page
  # holds the pipeline, a list holds only the name off `with_current_position`'s alias. Building a
  # Position per row to render one would put back the query that alias exists to avoid.
  test 'the format can be applied to a bare name' do
    assert_equal 'dev · doing', Card::Position.label(pipeline_name: 'dev', lane: 'doing')
    assert_equal 'triage', Card::Position.label(pipeline_name: nil, lane: 'triage')
  end

  # `coherent?` takes an id rather than a record, because the validation that asks it runs against
  # queued attributes where no pipeline has been loaded. See Card#lane_and_pipeline_agree.
  test 'coherence can be asked about a bare id' do
    assert Card::Position.coherent?(pipeline_id: dev.id, lane: 'doing')
    assert Card::Position.coherent?(pipeline_id: nil, lane: 'triage')
    assert_not Card::Position.coherent?(pipeline_id: nil, lane: 'doing')
    assert_not Card::Position.coherent?(pipeline_id: dev.id, lane: 'triage')
  end
end
