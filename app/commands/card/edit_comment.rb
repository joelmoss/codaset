# frozen_string_literal: true

# Changes a comment's body, by its author (Card::CommentCommand), and stamps it as edited. A body
# no different from the one it has changes nothing, and so is not marked as an edit.
class Card::EditComment < Card::CommentCommand
  prop :body, String

  def perform
    reload_comment!
    @comment.body = @body
    return @comment if !@comment.body_changed?

    @comment.edited_at = Time.current
    refuse!(:invalid, message: @comment.errors.full_messages.to_sentence) if !@comment.save
    record_comment_activity('edit_comment', @comment)
  end
end
