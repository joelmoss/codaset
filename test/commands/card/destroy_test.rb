# frozen_string_literal: true

require 'test_helper'

# Deleting a card confirms against the title the person saw in the dialog.
class Card::DestroyTest < ActiveSupport::TestCase
  setup do
    @card = Card.create!(title: 'Card', type: :feature, creator: users(:one),
                         organisation: organisations(:acme))
  end

  def destroy(title_digest) = Card::Destroy.call(card: @card, actor: users(:one), title_digest:)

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
end
