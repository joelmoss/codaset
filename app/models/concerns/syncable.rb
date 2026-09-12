# frozen_string_literal: true

# Makes a model's writes observable by connected browsers.
#
# Including this is the whole opt-in. Every save, destroy and — via Transition — every state
# change buffers a signal, and the buffer publishes once per record after the outermost
# transaction commits. See Sync::Buffer for why the work is buffered rather than broadcast
# straight from a commit hook.
#
# What goes on the wire is a signal, never rendered HTML: "stream X is now at id Y". Clients
# re-fetch their own authoritative HTML from the ordinary controller action. That keeps
# viewer-dependent rendering correct for free — Views::Cards::Show renders 'you' for the current
# user, and its toolbar embeds a per-session CSRF token that could never be broadcast to anyone.
#
#   class Card < ApplicationRecord
#     include ModelConcerns::Syncable
#   end
#
# ## Callback ordering does not matter
#
# Entries are added from inside the transaction and merge by record, so whichever contributor
# fires first creates the entry and the other merges into it. That makes the include-order of
# Stateful and Syncable in the host model irrelevant, which is worth having: Stateful appends its
# transition row from an `after_save`, so a single `update(title:, state:)` reaches the buffer
# twice by two different routes.
module ModelConcerns::Syncable
  extend ActiveSupport::Concern

  included do
    after_save { Sync::Buffer.add(self, operation: previously_new_record? ? :create : :update) }
    after_destroy { Sync::Buffer.add(self, operation: :destroy) }

    # The commit callback never fires on rollback, which is the rollback safety — but nothing
    # else clears the entry either. Dropping it here is what stops a savepoint rolling back
    # inside a surviving outer transaction from publishing a change that never happened.
    after_rollback { Sync::Buffer.discard(self) }
  end
end
