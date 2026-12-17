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

  test 'discussion still counts as activity without changing Undo after the assignee leaves' do
    @card.update!(assignee: users(:two))
    organisation_memberships(:two_acme).destroy!
    args = { card: @card, actor: users(:one) }
    travel 1.minute
    reply = add.value
    assert_equal Time.current, @card.reload.activity_at
    travel 1.minute
    Card::EditComment.call(**args, comment: reply, body: 'Revised')
    edited = Time.current
    assert_equal edited, @card.reload.activity_at
    travel 1.minute
    Card::EditComment.call(**args, comment: reply, body: 'Revised')
    assert_equal edited, @card.reload.activity_at
    Card::DeleteComment.call(**args, comment: reply)
    assert_equal Time.current, @card.reload.activity_at
    assert_equal 0, @card.history_seq
  end

  test 'a comment signals its page and collections ordered by activity' do
    Sync::Buffer.discard!
    Sync::Store.current.clear!
    streams = [Sync::Streams.for_record(@card.id),
               Sync::Streams.for_organisation_board(@card.organisation_id)]
    seq = @card.history_seq

    add

    assert_equal seq, @card.reload.history_seq
    card_head, board_head = Sync::Stream.head(streams).values_at(*streams)
    assert_not_nil card_head, "the card's page never heard"
    assert_not_nil board_head, 'the collection order may have changed'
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

  test 'an author cannot overwrite or delete a revision made since reading the comment' do
    args = { card: @card, actor: users(:one), comment:, original_body: comment.body }
    Card::EditComment.call(**args, body: 'Revised')

    assert_equal :conflict, Card::EditComment.call(**args, body: 'Older draft').reason
    assert_equal :conflict, Card::DeleteComment.call(**args).reason
    assert_equal 'Revised', comment.reload.body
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
