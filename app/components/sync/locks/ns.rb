# frozen_string_literal: true

module Components
  # Marks the fields somebody else is editing, on a card someone else may also have open.
  #
  #   render Components::Sync::Locks.new(card) do
  #     …the form…
  #   end
  #
  # Renders nothing of its own. Everything it shows is added to the form's existing fields by
  # `ns.js` off the lock channel, so the server-rendered form is unchanged whether or not anyone
  # else is here — and a page with no JavaScript, or no connection, is the form exactly as it was.
  #
  # **Advisory.** Nothing here disables a field or blocks a submit. See Sync::Lock for why: a lock
  # that could stop you typing would have to be right about a browser that may have been closed for
  # twenty seconds, and being wrong costs more than the collision it prevents.
  class Sync::Locks < Application
    register_element :sync_locks

    prop :card, ::Card, :positional

    def view_template(&)
      # An unsaved card has no id to lock against, and nobody else can be looking at it. The form
      # renders bare rather than inside an element with nothing to do.
      return yield if @card.new_record?

      sync_locks(card: @card.id, &)
    end
  end
end
