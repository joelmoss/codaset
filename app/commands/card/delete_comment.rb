# frozen_string_literal: true

# Deletes a comment, by its author (Card::CommentCommand). Nothing refers to a comment, so it is
# deleted rather than archived.
class Card::DeleteComment < Card::CommentCommand
  def perform
    reload_comment!
    @comment.destroy!
  end
end
