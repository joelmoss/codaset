# frozen_string_literal: true

# Comments on a card, as its actor, who must be able to see it (Card::Command). A blank body is
# refused as `invalid`, with the error left on the comment the result answers, so a form can show
# it. Takes no lock: a comment writes nothing of the card (Comment).
class Card::AddComment < Card::Command
  prop :body, String

  def perform
    comment = ::Comment.new(card: @card, author: @actor, body: @body)
    refuse!(:invalid, message: comment.errors.full_messages.to_sentence) if !comment.save
    comment
  end
end
