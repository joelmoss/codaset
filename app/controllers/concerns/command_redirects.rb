# frozen_string_literal: true

# Answers a command (ADR 0003) run from an ordinary form: what happened as a notice, or the
# command's refusal as an alert, then a redirect.
#
# The block is given the command's value and answers the notice. A refusal goes back to
# `refused_to`, which is `to` unless the page that offered the change is somewhere else. `to` may
# be a proc of the value, for a page that only exists once the command has run.
#
# A command that answers a Card::UndoToken gets the undo bar in place of the notice. `undo_card` is
# the card it undoes, when `to` is another card's page.
#
# CardsController answers its commands its own way, because they also answer the board's sync write
# and may need confirming.
module ControllerConcerns::CommandRedirects
  private

    def redirect_after_command(result, to:, refused_to: to, undo_card: nil, status: :see_other)
      if result.ok?
        message = yield(result.value)
        if result.value.is_a?(Card::UndoToken)
          flash[:undo] = result.value.to_flash(message, card_id: undo_card&.id)
        else
          flash[:notice] = message
        end
        redirect_to (to.respond_to?(:call) ? to.call(result.value) : to), status:
      else
        flash[:alert] = result.message
        redirect_to refused_to, status:
      end
    end
end
