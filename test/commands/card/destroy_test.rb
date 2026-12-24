# frozen_string_literal: true

require 'test_helper'

# Deleting a card confirms against the title the person saw in the dialog.
class Card::DestroyTest < ActiveSupport::TestCase
  setup do
    @card = Card.create!(title: 'Card', type: :feature, creator: users(:one),
                         organisation: organisations(:acme))
  end

  def destroy(title_digest, **)
    Card::Destroy.call(card: @card, actor: users(:one), title_digest:, **)
  end

  test 'deletes the card whose title was confirmed' do
    assert_predicate destroy(Card::Destroy.title_digest(@card)), :ok?
    assert_not Card.exists?(@card.id)
  end

  # A delete changes no field, so the edit refusal's "That field has changed" is the wrong story.
  test 'refuses a renamed card with wording of its own' do
    digest = Card::Destroy.title_digest(@card)
    Card.find(@card.id).update!(title: 'Renamed meanwhile')

    result = destroy(digest)

    assert_predicate result, :refused?
    assert_equal :renamed_before_delete, result.reason
    assert Card.exists?(@card.id)
  end

  test 'a parent leaves its children standing, each saying what it lost' do
    children = %w[One Two].map do |title|
      Card.create!(title:, type: :bug, creator: users(:one), organisation: organisations(:acme))
          .tap { Card::SetParent.call(card: it, actor: users(:one), parent: @card) }
    end

    title_digest = Card::Destroy.title_digest(@card)
    assert_equal :children_changed_before_delete, destroy(title_digest).reason
    children_digest = Card::Destroy.children_digest(@card)
    assert_predicate destroy(title_digest, children_digest:), :ok?

    children.each do |child|
      assert_nil child.reload.parent_id
      event = child.events.oldest_first.last
      assert_equal %w[remove_parent Card], [event.action, event.details['other_card_title']]
    end
  end

  test 'a child leaves its parent and siblings, and the parent says which one went' do
    parent, sibling = %w[Parent Sibling].map do |title|
      Card.create!(title:, type: :bug, creator: users(:one), organisation: organisations(:acme))
    end
    [@card, sibling].each { Card::SetParent.call(card: it, actor: users(:one), parent:) }

    assert_predicate destroy(Card::Destroy.title_digest(@card)), :ok?

    assert_equal [sibling], parent.children.reload.to_a
    assert_equal 'Card', parent.events.oldest_first.last.details['other_card_title']
  end
end
