# frozen_string_literal: true

# Comments on a card, as its actor, who must be able to see it (Card::Command), and answers the
# comment. A body blank once trimmed is refused as `invalid`, with the model's message.
class Card::AddComment < Card::Command
  prop :body, String

  def perform
    lock_in_order!(cards: [@card])
    comment = ::Comment.new(card: @card, author: @actor, body: @body)
    refuse!(:invalid, message: comment.errors.full_messages.to_sentence) if !comment.save
    record_comment_activity('add_comment', comment)
  end
end
