# frozen_string_literal: true

# Commenting on a card, from its page: adding one, and its author editing or deleting it. Each is
# a command (Card::AddComment, Card::EditComment, Card::DeleteComment), which decides who may.
# Every answer goes back to the card's page, at the comment written, or at the comments when one
# was deleted; a refusal says why there.
class CommentsController < ApplicationController
  before_action :set_card
  before_action :set_comment, only: %i[update destroy]

  def create
    result = Card::AddComment.call(card: @card, actor: Current.user, body: body_param)
    redirect_after_command(result, to: ->(comment) { at(comment) }, refused_to: at_comments) do
      nil
    end
  end

  def update
    result = Card::EditComment.call(card: @card, comment: @comment, actor: Current.user,
                                    body: body_param)
    redirect_after_command(result, to: at(@comment), refused_to: at(@comment)) { nil }
  end

  def destroy
    result = Card::DeleteComment.call(card: @card, comment: @comment, actor: Current.user)
    redirect_after_command(result, to: at_comments) { t('flash.comments.deleted') }
  end

  private

    def set_card = @card = Card.visible_to(Current.user).find(params[:card_id])

    # Among the card's own comments, so this says nothing of a comment on another card; one deleted
    # meanwhile, or never on this card, is said to be gone rather than a 404.
    def set_comment
      @comment = @card.comments.find_by(id: params[:id])
      return if @comment

      flash[:alert] = t('commands.refused.comment_gone')
      redirect_to at_comments, status: :see_other
    end

    def body_param = params.expect(comment: [:body])[:body].to_s

    def at(comment) = card_path(@card, anchor: view_context.dom_id(comment))
    def at_comments = card_path(@card, anchor: 'comments')
end
