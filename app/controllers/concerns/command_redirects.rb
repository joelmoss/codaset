# frozen_string_literal: true

# Answers a command (ADR 0003) run from an ordinary form: what happened as a notice, or the
# command's refusal as an alert, then a redirect.
#
# The block is given the command's value and answers the notice. A refusal goes back to
# `refused_to`, which is `to` unless the page that offered the change is somewhere else. `to` may
# be a proc of the value, for a page that only exists once the command has run.
#
# CardsController answers its commands its own way, because a card's command also answers the
# board's sync write and offers an Undo.
module ControllerConcerns::CommandRedirects
  private

    def redirect_after_command(result, to:, refused_to: to, status: :see_other)
      if result.ok?
        flash[:notice] = yield(result.value)
        redirect_to (to.respond_to?(:call) ? to.call(result.value) : to), status:
      else
        flash[:alert] = result.message
        redirect_to refused_to, status:
      end
    end
end
