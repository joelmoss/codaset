# frozen_string_literal: true

require 'test_helper'

# Commenting: Card::AddComment, Card::EditComment and Card::DeleteComment, and who may.
class Card::CommentTest < ActiveSupport::TestCase
  setup do
    @card = Card.create!(title: 'Card', type: :feature, creator: users(:one),
                         organisation: organisations(:acme),
                         state: statuses(:acme_plan_doing).id)
  end

  def add(actor: users(:one), body: 'Looks good')
    Card::AddComment.call(card: @card, actor:, body:)
  end

  def comment = @comment ||= add.value

  test 'adds a comment by its actor, keeping its markdown' do
    result = add(body: "\n\n    code\n  ")

    assert_predicate result, :ok?
    assert_equal ['    code', users(:one)], result.value.values_at(:body, :author)
    assert_not_predicate result.value, :edited?
  end

  test 'a comment writes nothing of the card, and signals its page but not the board' do
    Sync::Buffer.discard!
    Sync::Store.current.clear!
    streams = [Sync::Streams.for_record(@card.id),
               Sync::Streams.for_organisation_board(@card.organisation_id)]
    seq = @card.history_seq

    add

    assert_equal seq, @card.reload.history_seq
    card_head, board_head = Sync::Stream.head(streams).values_at(*streams)
    assert_not_nil card_head, "the card's page never heard"
    assert_nil board_head, 'a board shows no comments, so it has nothing to refetch'
  end

  test 'a blank comment is refused' do
    assert_equal :invalid, add(body: "  \n ").reason
    assert_not Comment.exists?(card: @card)
  end

  test 'nobody who cannot see the card may comment on it' do
    assert_equal :not_visible, add(actor: outsider).reason
  end

  test 'its author edits it, marking it edited' do
    result = Card::EditComment.call(card: @card, comment:, actor: users(:one), body: 'Changed')

    assert_predicate result, :ok?
    assert_equal 'Changed', comment.reload.body
    assert_predicate comment, :edited?
  end

  test 'an edit that changes nothing is not an edit' do
    Card::EditComment.call(card: @card, comment:, actor: users(:one), body: comment.body)

    assert_not_predicate comment.reload, :edited?
  end

  test 'nobody else edits or deletes it' do
    edit = Card::EditComment.call(card: @card, comment:, actor: users(:two), body: 'Mine now')
    delete = Card::DeleteComment.call(card: @card, comment:, actor: users(:two))

    assert_equal %i[not_comment_author not_comment_author], [edit.reason, delete.reason]
    assert_equal 'Looks good', comment.reload.body
  end

  test 'its author deletes it' do
    assert_predicate Card::DeleteComment.call(card: @card, comment:, actor: users(:one)), :ok?
    assert_not Comment.exists?(comment.id)
  end

  test 'a comment deleted meanwhile is refused as gone' do
    Comment.find(comment.id).destroy!

    assert_equal :comment_gone,
                 Card::EditComment.call(card: @card, comment:, actor: users(:one), body: 'x').reason
  end

  test 'a comment is changed only through the card it is on' do
    other = Card.create!(title: 'Other', type: :feature, creator: users(:one),
                         organisation: organisations(:acme), state: statuses(:acme_plan_doing).id)

    assert_equal :comment_not_on_card,
                 Card::DeleteComment.call(card: other, comment:, actor: users(:one)).reason
  end

  private

    def outsider = User.create!(email_address: 'outsider@example.com')
end
