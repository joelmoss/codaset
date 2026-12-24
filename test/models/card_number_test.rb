# frozen_string_literal: true

require 'test_helper'

# A number means one card for good (ADR 0006).
class CardNumberTest < ActiveSupport::TestCase
  setup do
    @codaset = project('Codaset')
    @hue = project('Hue')
  end

  def me = users(:one)

  def project(name, organisation: organisations(:acme), **)
    Project.create!(name:, organisation:, **)
  end

  def card(project = @codaset, organisation: organisations(:acme), creator: me)
    Card.create!(title: 'Card', type: :chore, creator:, organisation:, project:)
  end

  def relocate(card, project)
    Card::Relocate.call(card:, actor: me, project:).tap { assert_predicate it, :ok? }
  end

  def found(text, user: me)
    Card::DashboardQuery.new(user:).cards(search: text).to_a
  end

  test 'counts up in each project, and a card in none has no number' do
    assert_equal %w[CODA-1 CODA-2], Array.new(2) { card.number }
    assert_equal 'HUE-1', card(@hue).number
    assert_nil card(nil).number
  end

  test 'a deleted card takes its number with it' do
    card
    card.destroy!
    assert_equal 'CODA-3', card.number
  end

  test 'a card that moves gets a number there, and has its old one again when it goes back' do
    moved = card
    card(@hue)
    undo = relocate(moved, @hue).value
    assert_equal 'HUE-2', moved.number
    assert_equal [moved], found('CODA-1')

    result = Card::Undo.call(card: Card.find(moved.id), actor: me, **undo.to_h)
    assert_predicate result, :ok?
    assert_equal 'CODA-1', Card.find(moved.id).number
    assert_equal [moved], found('HUE-2')
    assert_equal 'HUE-3', card(@hue).number
  end

  test 'a card in no project keeps its old numbers, and gets one when it joins a project' do
    left = card
    Projects::Destroy.call(project: @codaset, actor: me)
    left = Card.find(left.id)
    assert_nil left.number
    assert_equal [left], found('coda-1')

    relocate(left, @hue)
    assert_equal 'HUE-1', left.number
  end

  test 'a new code keeps the old numbers working' do
    numbered = card
    @codaset.update!(code: 'cds')
    assert_equal 'CDS-1', Card.find(numbered.id).number
    assert_equal [numbered], found('CODA-1')
    assert_equal [numbered], found(' cds-1 ')
  end

  test 'finds only the whole number, and only for somebody who can see the card' do
    12.times { card }
    theirs = card(project('Codaset', organisation: organisations(:globex)),
                  organisation: organisations(:globex), creator: users(:two))
    assert_equal 'CODA-1', theirs.number

    assert_equal ['CODA-1'], found('CODA-1').map(&:number)
    assert_not_includes found('CODA-1'), theirs
    assert_empty found('CODA-99999999999')
  end

  test 'an import numbers its cards by age, whatever order it made them in' do
    first = card
    newer, older = CardNumber.by_age do
      [1, 2].map { |days| card.tap { it.update!(created_at: days.days.ago) } }
    end
    numbers = [first, older, newer].map { Card.find(it.id).number }
    assert_equal %w[CODA-1 CODA-2 CODA-3], numbers
  end
end
