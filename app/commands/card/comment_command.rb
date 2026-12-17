# frozen_string_literal: true

# A write to a comment already made: Card::EditComment and Card::DeleteComment. Only its author
# may make one, and only while they can still see its card (Card::Command). The comment is read
# again under the card lock, so one deleted since the page showed it is refused as gone.
class Card::CommentCommand < Card::Command
  prop :comment, ::Comment
  prop? :original_body, String

  private

    def run
      refuse!(:comment_not_on_card) if @comment.card_id != @card.id
      super
    end

    def reload_comment!
      lock_in_order!(cards: [@card])
      @comment = ::Comment.find_by(id: @comment.id) || refuse!(:comment_gone)
      refuse!(:not_comment_author) if @comment.author_id != @actor.id
      conditional = !Literal::Undefined.equal?(@original_body)
      refuse!(:conflict) if conditional && @comment.body != @original_body
    end
end
