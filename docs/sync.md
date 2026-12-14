# Real-time updates

Ask which open pages become wrong after a write, including pages that no longer show the record.
Each such page must subscribe to a stream the write signals. Check the audience against access
rules, not just against the publisher. A card's assignee alone cannot grant access.

Use a shared dependency stream when many pages display the same fact. For example, entering or
leaving a blocking column changes which moves other cards may offer. Notify the affected project
and status counts, including the no-project group, rather than touching every watching card.
Account for both ends of a move. A destroy loses transition history, so capture the old position
while it still exists. Discard per-write bookkeeping on rollback as well as commit.

`Sync::Buffer` combines signals and publishes after commit. Broadcast an invalidation, never one
viewer's HTML. Each viewer fetches their own fragment with their permissions and session.

Read stream heads **before** loading content. A stale head can cause an extra fetch; a new head
on stale content can hide a change forever. A browser adopts heads only after rendering their
fragment successfully. Compare IDs for equality, not order: Redis can restart. Field locks
indicate who else is typing, never who is allowed to save.

See `test/models/sync`, `test/controllers/sync_fragment_test.rb` and
`app/components/sync/runtime/sequencer.test.js` for failure cases.
