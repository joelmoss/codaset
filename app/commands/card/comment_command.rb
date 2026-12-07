# frozen_string_literal: true

# A write to a comment already made: Card::EditComment and Card::DeleteComment. Only its author
# may make one, and only while they can still see its card (Card::Command). The comment is read
# again in the transaction, so one deleted since the page showed it is refused as gone. It takes no
# lock: a comment is nobody else's to write, and no card row is written (Comment).
class Card::CommentCommand < Card::Command
  prop :comment, ::Comment

  private

    def run
      refuse!(:comment_not_on_card) if @comment.card_id != @card.id
      super
    end

    def reload_comment!
      @comment = ::Comment.find_by(id: @comment.id) || refuse!(:comment_gone)
      refuse!(:not_comment_author) if @comment.author_id != @actor.id
    end
end
