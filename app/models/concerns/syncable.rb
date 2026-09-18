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
# ## Where a signal comes from
#
#   card.update(title:, state:)
#        │
#        ├── after_save (this concern) ─────────┐
#        │                                      │
#        └── Stateful's after_save               ├──▶ Sync::Buffer  ── merge by record
#             └── transitions.create!            │        │
#                  └── Transition's after_create ┘        │
#                                                         ▼
#                                          after_all_transactions_commit
#                                                         │
#                                            XADD + publish, ONCE per stream
#
# Three arrows into the buffer, one broadcast out. The merge is what makes that true, and it is
# also what makes the include-order of Stateful and Syncable irrelevant.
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

  # The streams this write must bump, given a Sync::Snapshot of the record either side of it.
  #
  # The default reads both halves of the snapshot, so a record that moves between tenants or
  # between people notifies the side it left as well as the side it joined — the case everyone
  # forgets is the *old* one, and forgetting it leaves the record sitting on someone's board
  # forever, 404ing when they click it. That union is why the pair is carried this far at all.
  #
  # An override naming one stream of its own wants a single value rather than the pair, and asks
  # the snapshot for it: `snapshot[:project_id]`. Which half that came from, and whether the keys
  # were strings or symbols, are the snapshot's business — see Sync::Snapshot.
  #
  # Defaults to Card's mapping because Card is what the collection streams are named after.
  # Anything else a page renders — an organisation's name, a project's name — overrides this with
  # its own stream. See Sync::Streams for why those get streams of their own rather than bumping
  # every card they contain.
  def sync_streams(snapshot)
    Sync::Streams.for_write(before: snapshot.before, after: snapshot.after)
  end
end
