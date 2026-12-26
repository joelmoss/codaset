# frozen_string_literal: true

require 'test_helper'

# The comment endpoints' wiring. What each command decides is tested with the command
# (Card::CommentTest); this tests parameters in and the card page out, at the comment.
class CommentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:two))
    @card = Card.create!(title: 'Story', type: :feature, creator: users(:one),
                         organisation: organisations(:acme), state: statuses(:acme_plan_doing).id)
  end

  def mine = @card.comments.create!(author: users(:two), body: 'Mine')

  test 'a comment is added, and the page shows it' do
    post card_comments_path(@card), params: { comment: { body: 'First **thought**' } }

    comment = @card.comments.sole
    assert_redirected_to card_path(@card, anchor: "comment_#{comment.id}")
    follow_redirect!
    assert_select "#comment_#{comment.id} strong", text: 'thought'
    assert_select "#comment_#{comment.id}_edit", 1, 'its author may edit it'
  end

  test 'authors with the same display name are identified in the thread without hovering' do
    comments = %w[sam.lee@example.com sam.lee@example.org sam-lee@example.net].map do |email|
      author = User.create!(email_address: email)
      @card.organisation.organisation_memberships.create!(user: author)
      @card.comments.create!(author:, body: 'A note')
    end
    other = @card.comments.create!(author: users(:one), body: 'Another note')
    @card.comments.create!(author: users(:one), body: 'A follow-up')

    get card_path(@card)

    comments.each do |comment|
      assert_select "#comment_#{comment.id} header span", text: comment.author.email_address
    end
    assert_select "#comment_#{other.id} header span", text: 'One'
  end

  test 'an edit is saved' do
    comment = mine
    patch card_comment_path(@card, comment), params: { comment: { body: 'Changed' } }

    assert_redirected_to card_path(@card, anchor: "comment_#{comment.id}")
    assert_equal 'Changed', comment.reload.body
  end

  test 'a delete goes back to the comments' do
    comment = mine
    delete card_comment_path(@card, comment)

    assert_redirected_to card_path(@card, anchor: 'comments')
    assert_equal I18n.t('flash.comments.deleted'), flash[:notice]
    assert_not Comment.exists?(comment.id)
  end

  test 'a refusal says why on the card page' do
    comment = @card.comments.create!(author: users(:one), body: 'Not yours')
    delete card_comment_path(@card, comment)

    assert_equal I18n.t('commands.refused.not_comment_author'), flash[:alert]
    follow_redirect!
    assert_select "#comment_#{comment.id}_edit", 0, "nobody else's comment offers an Edit"
  end

  test 'a comment deleted meanwhile is said to be gone, not a 404' do
    comment = mine
    comment.destroy!
    patch card_comment_path(@card, comment), params: { comment: { body: 'Too late' } }

    assert_redirected_to card_path(@card, anchor: 'comments')
    assert_equal I18n.t('commands.refused.comment_gone'), flash[:alert]
  end

  test 'a comment on another card reads as gone here, and is left alone' do
    other = Card.create!(title: 'Other', type: :feature, creator: users(:one),
                         organisation: organisations(:acme), state: statuses(:acme_plan_doing).id)
    theirs = other.comments.create!(author: users(:two), body: 'Elsewhere')
    delete card_comment_path(@card, theirs)

    assert_equal I18n.t('commands.refused.comment_gone'), flash[:alert]
    assert Comment.exists?(theirs.id)
  end
end
