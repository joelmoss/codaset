# TODOS

Outstanding work captured during planning. Pull from this list before starting a new
focused PR; cross items off when shipped.

Organised by component, then by priority (P0 at the top). P0 blocks the next release, P1 should
land this cycle, P2 is important once P0/P1 are clear, P3 waits on adoption or usage data, P4 is
someday.

## Cards

### A surface for moving a card backwards or sideways between pipelines

**What:** A "Move to…" control on the card page, letting a user send a card to any active pipeline
in its project, or back to triage.

**Why:** The card form renders no position control, and a Kanban drag only changes lane. The only
pipeline move left is Advance, which goes forward one step. A card advanced one pipeline too far
cannot be brought back by any UI.

**Pros:** Closes the one functional gap this change ships with; the natural home for bulk moves.

**Cons:** A third position control beside Advance and Pause; needs a rule for which lane a moved
card lands in (probably `todo`).

**Context:** Deliberate — position was taken off the form so the triage/pipeline pair can never be
posted inconsistently. `Card#pipeline_id=` and the position validations already exist to serve
this; it is UI work, not model work.

**Effort:** S · **Priority:** P1 · **Depends on:** nothing

### An audit trail for close and reopen

**What:** Record close and reopen as events, so "who closed this, when, and why" survives a reopen.

**Why:** Closure is three columns on `cards`, and `reopen!` clears all three. Reopening erases the
only record the card was ever closed. The previous `closed:*` transitions kept that permanently.

**Pros:** Restores parity; a card closed as `duplicate`, reopened, then closed as `complete` tells
its own story.

**Cons:** Needs somewhere to put the events — a `stream` column on `transitions` so the table
carries two independent streams, or a small `card_closures` table.

**Context:** A regression against the pre-pipeline behaviour, taken knowingly. The columns stay
either way; the events are additive.

**Effort:** M · **Priority:** P2 · **Depends on:** cheapest alongside other `transitions` schema work

### A card can enter a pipeline while it is being archived

**What:** Serialise pipeline lifecycle changes against card moves.

**Why:** A move validates the pipeline as active, `drain_and_archive!` then empties and archives it,
and the move lands afterwards. The card ends up in an archived pipeline — a state the design says
cannot exist, and one with no exit.

**Pros:** Closes the one window where the archive invariant can be violated. The fix is a row lock
on the pipeline inside the move, revalidated under it.

**Cons:** A second lock on a path that already locks the card, so lock ordering (pipeline, then
card) has to be consistent or it deadlocks.

**Context:** `Stateful#write_transition!` already takes `lock!` on the card. `drain_and_archive!`
now takes a pipeline lock before draining cards, matching board reorders. Ordinary pipeline-entry
validation still happens outside that protocol, so it can race with archival. This remains a
correctness hole rather than a performance issue.

**Effort:** S · **Priority:** P2 · **Depends on:** nothing

### Drag-to-reorder pipelines

**What:** Replace the `position` number field on the pipelines index with drag-to-reorder.

**Why:** Typing position numbers is fine for five pipelines and tedious beyond that.

**Cons:** Needs a bulk reorder endpoint; positions are renumbered contiguously on save already.

**Effort:** S · **Priority:** P3 · **Depends on:** nothing

### Badge contrast in card lists

**What:** Apply the card page's badge-text fix (FINDING-014, `524632c`) to
`app/components/card/list/ns.module.css`, which carries its own copy of the tone colours.

**Why:** On the card page the raw tones measured 2.9:1 (amber), 4.2:1 (blue) and 4.4:1 (slate)
in light mode at 0.75rem. The list almost certainly matches. Found by /design-review on master,
2026-11-14 (run 2, medium, color).

**Pros:** One rule per tone; the mix (62% tone, 38% `--text-1`) is already proven on the card page.

**Cons:** Two copies of the tones stay in two files; a shared badge stylesheet would be the
lasting fix.

**Effort:** S · **Priority:** P2 · **Depends on:** nothing

### Card page: drop the boxes around Description and Details

**What:** Lay out the description and the details list directly on the page, with spacing and
dividers, rather than as shadowed panels (FINDING-020). Keep the Activity list and the
close-as-complete prompt boxed, since those group repeated rows or carry an action.

**Why:** Both outside reviewers answered "are cards necessary?" with NO. On a phone the page is a
vertical stack of boxes (hard rejection #7, "app UI made of stacked cards"). Found by
/design-review on master, 2026-11-14 (run 2, medium, AI slop).

**Pros:** A calmer page that reads as one document; less chrome at phone width.

**Cons:** A visible layout change, and a taste call; the sticky Details aside needs another way to
read as secondary.

**Effort:** S · **Priority:** P3 · **Depends on:** nothing

### Card page polish (run 2 leftovers)

**What:**
- "Moved here" in Details repeats the newest Activity row's time; drop it or make it say
  something the list does not (FINDING-021).
- Replace the ad-hoc rem spacing values in `app/views/cards/show.module.css` (0.15, 0.35, 0.4,
  0.45rem) with multiples of `--space`.
- Move the two `rgba()` literals in the shared button shadow (`lib/themes/elements.css`) into a
  token, as DESIGN.md asks.

**Why:** Deferred from /design-review run 2. Report: `~/.gstack/projects/joelmoss-codaset/designs/design-audit-20261114/`.

**Effort:** S · **Priority:** P3 · **Depends on:** nothing

## Workroom landing page

Deferred by /design-review of `/workroom` on 2026-11-16 (branch `workroom-codaset-style`).

### Proof and objections on the landing page

**What:** Answer the visitor's likely objections where they arise (what leaves the Mac, what an
agent can touch), and put a real quote or figure beside the strongest claims.

**Why:** A Persuade page without them reads as a feature list. The audit's craft gate files each
missing one as High, but the content has to come from us: nothing may be invented. The risk
reversal it also asked for is done: the hero and the closing download say Workroom is free and
open source.

**Pros:** The biggest conversion gain on the page.

**Cons:** Needs real quotes.

**Effort:** M · **Priority:** P2 · **Depends on:** the copy and proof to use

### Landing page copy and assets

**What:**
- A phone-sized cut of the hero video. At 375px the full window is unreadable, and a CSS crop
  does not rescue it (tried 2026-11-16: a square crop at about twice the scale is still
  illegible, and the action moves around the frame, so half the crops show an empty terminal).
  It needs its own footage, framed on one pane.
- Cut the copy toward the craft lint's budget (the hero paragraph is 36 words against about 12)
  and lean less on em dashes.
- Re-export the hero video's poster frame in the new look (the share image is done).

**Why:** These came across from the old page unchanged.

**Effort:** S · **Priority:** P3 · **Depends on:** new footage for the phone cut

## Sync

### Server-authored DOM ops as a fast path

**What:** For writes whose effect on the DOM is known and small — a card moving column, a counter
changing — broadcast the operation itself rather than a signal, and let the client apply it without
refetching.

**Why:** `PER_COLUMN_LIMIT` is the argument. A card moving into a full column pushes one out, and
the client cannot know which without asking. But most writes are not that, and for those the
refetch is a whole rendered board to move one node.

**Pros:** Removes the refetch from the common path entirely. The stream already stores a payload
per entry, so the transport exists.

**Cons:** Two code paths that must agree about what a write does to a page, and the failure mode
when they disagree is a board that looks right and is wrong. Every op needs a matching "and if you
cannot apply it, refetch" fallback, which is the current behaviour anyway — so the fast path has to
be clearly worth its own existence.

**Context:** Deferred, not excluded, in the sync plan. `Sync::Buffer::Entry#payload` already carries
`type`, `id`, `operation` and `actor_id`.

**Effort:** L
**Priority:** P4
**Depends on:** Evidence that refetch volume is actually a problem — the client-side floor
(`Sequencer#minIntervalMs`) took the measured worst case from ten refetches to four.

**Status (reviewed, not started).** The gate is further away than when this was written, not
closer. Shared fragments now mean N tabs in one browser cost one fetch between them rather than N,
on top of the floor already taking ten to four. Building a second code path that must agree with
the first — where the failure mode is a board that looks right and is wrong — against a gate that
keeps receding is the wrong trade. Revisit if refetch volume shows up in a real profile, which
needs production traffic that does not exist yet.

### Fractional indexing for manual card order

**What:** Replace integer `board_position` ranks with fractional positions so most inserts touch
one card rather than renumbering the destination lane.

**Why:** Manual ordering now exists. A reorder serializes writes per pipeline and renumbers the
full destination lane, including cards beyond the board's 50-card display limit. Large lanes can
therefore require many updates for one drag.

**Pros:** Smaller transactions and less contention for large, busy boards.

**Cons:** Keys can grow under repeated inserts and need occasional rebalancing. Concurrent inserts
need a defined collision policy and deterministic tie-breaking.

**Context:** `CardsController#kanban_columns_for` sorts by `board_position`, then descending creation
time and ID. Drops carry a before/after card anchor, so the server can preserve the chosen position
without the client knowing about hidden cards.

**Effort:** M
**Priority:** P4
**Depends on:** Evidence of ordering latency or contention on large lanes.

**Status (not started).** Manual ordering has shipped using integer ranks. Fractional indexing
remains a performance improvement; measure the existing path before replacing it.

## Models

### Deleting an account

**What:** A way for a user to delete their own account, and something for it to do with the work
they leave behind.

**Why:** `User#destroy` returns false for everybody today, and always will: a user owns their
personal organisation from the moment they are created, and `created_organisations` is
`dependent: :restrict_with_error`. Nothing in the app calls it, so nothing is broken — but there
is no path off the platform, which is a problem the moment there are real accounts.

**Pros:** The mechanism is already in one place, so the decision is a small diff once it is made.

**Cons:** Needs an answer for the cards and the shared organisations they created, and those
answers are product decisions rather than model ones — destroy, transfer to another member, or
anonymise the creator.

**Context:** Deliberate as of the personal-organisation change. `test/models/user_test.rb`
asserts the current behaviour so a future change to it is a visible one.

**Effort:** M · **Priority:** P3 · **Depends on:** a product answer for the orphaned work

## Completed

### A pause control for the /workroom hero video and headline

Done in 94fc14d: the video has an always-visible pause/play button, and the headline runs once
and settles (WCAG 2.2.2).

### Scope `CardsController#collection` to cards visible to the current user

Shipped. `collection` is `Card.visible_to(Current.user)`, and `Card.visible_to` is the scope the
whole sync layer's stream naming is derived from — `Sync::Streams` is written as its exact dual and
tested against it directly, so a card is published to precisely the people the scope would let read
it. The orphan case the entry called a product decision was settled as creator-or-assignee.

### Extending sync to organisations and projects

Shipped as T19. Both are `Syncable` and signal on streams of their own (`org:<id>`, `project:<id>`)
rather than fanning out through the cards they contain — an organisation with ten thousand cards
would otherwise pay ten thousand stream entries to change one word.

### Convert remaining model-validation messages to locale keys

Already done — the entry's premise ("other models likely still inline strings") was a guess, and
verifying it found nothing to sweep. Every `errors.add` in `app/` passes a symbol:

- `Card#type` `:unsupported_state`, `#organisation_id` `:unauthorised`,
  `#project` `:requires_organisation` / `:organisation_mismatch`
- `Stateful#state` `:unreachable`
- `Crud` `:moved_by_someone_else`

All six resolve in `config/locales/en.yml`. No inline flash message strings (the only `flash[]`
writes are a development-only OTP code), and no `message:` options anywhere in `app/`.

### Project scoping on the Kanban (`?project_id=`)

Done, then **superseded**: the board now *requires* a project rather than filtering to one.

Pipelines are rows owned by a project with editable names, so a board keyed on a name across
projects moved cards between boards on a rename and merged two projects' unrelated `review`
pipelines into one column. Columns come from pipeline **ids** now, which only exist inside one
project's scope.

The "falls back to the whole board" behaviour went with it — there is no set of columns an
unscoped board could draw. `/cards` resolves to `?project_id=`, else the project remembered in the
session, else straight through when the viewer has exactly one; failing all three it renders a
picker rather than guessing. A forbidden or unknown id falls through to the picker, so it still
never confirms that someone else's project exists.

### Remove the N+1 on `current_state` in card lists

Done, and extended. `Stateful.with_current_state` folds the lane into the row; `Card.with_current_position`
adds the pipeline name alongside it, so a list rendering "dev · doing" per row costs one query
rather than two per card.

### The `type` x `state` graph hazard

Gone rather than fixed: card type no longer selects a workflow, so there is no per-type graph for a
type change to strand a card in. `Card#type_supports_state` and its locale key are deleted.

### One WebSocket per browser, not one per tab

> Presence was removed on 2026-09-17, and with it the `hello`/replay handshake described below.
> `<sync-stream>` still follows per browser; the rest of this entry is the record of how it got
> there, not a description of the code.

Done, by routing `<sync-presence>` through leader election rather than the SharedWorker the entry
offered as the alternative. Two facts settled the fork:

- Action Cable connects lazily. `ensureActiveConnection` fires from `subscriptions.add` and nowhere
  else, so a tab that subscribes to nothing opens no WebSocket. `<sync-stream>` was already a
  follower in duplicate tabs; presence was the only thing still holding a socket open in each.
- The entry's stated Con — "presence is per-connection by design" — does not bite. The roster
  de-duplicates by user, so counting browsers instead of tabs renders identically, and the
  heartbeat is server-side `periodically`, so a backgrounded leader cannot let anyone age out.

The one thing it did need beyond wiring: a tab that opens *after* the last broadcast holds no
subscription to ask with, so `Leader` gained a `hello`/replay of its last message. Gap detection
covers everything after you start listening; nothing covered what happened before.

Verified in real Chromium, two tabs in one browser context: the second renders the roster, two
locks are held (board and presence, one each), and the roster still says one person.

### Share one fetched fragment across tabs

Done. The leader publishes the fragment it rendered; a follower takes it when the URL matches
instead of asking the server for a byte-identical answer.

The entry asked for the ordering argument to be re-made rather than assumed, so: sequencer.js's
rule is that an id is only ever adopted for content this tab actually rendered. A pushed fragment
keeps that — `heads` and `html` travel together exactly as they do out of a fetch, and the
sequencer still morphs before it adopts. What needed checking was that the HTML is the HTML this
tab would have asked for. Same browser already means same session and same viewer, so the URL is
the only variable left, and two board tabs on different phases share a subscription (and therefore
a leader) while needing entirely different fragments. Mismatches are dropped.

The fallback is the existing path rather than new machinery: a follower waits 150ms for a fragment
and otherwise fetches. A silent leader, a failed fetch, a tab that died mid-flight all land in the
same place, so there is nothing to starve on and no liveness protocol to get wrong. A leader also
publishes only after its own morph succeeded, so it never recommends a render it could not use.

### Soft-lock UI for fields someone else is editing

Done. `Sync::Lock` (an expiring set per card), `Sync::LockChannel`, and a
`<sync-locks>` element that claims a field on focus, releases it on blur, refreshes while you stay
in it, and marks the labels of fields other people hold.

The entry's own Con was that a lock is decoration and decoration has to earn its complexity. It
earns it on the row of the conflict table nothing else covers: baseline diffing already protects
two people editing *different* fields, and has nothing to say when they want the same one. That
still resolves last-write-wins — this only makes it visible first.

Advisory throughout, exactly as the entry demanded. No controller consults a lock, nothing is
disabled, no submit is blocked, and the marker sits on the label rather than the control so it
cannot read as "you may not type here".

Keyed on the person rather than the connection, so a second tab never locks you out of a field you
already hold. A closing tab releases everything it held instead of waiting out the TTL, because a
closed tab blurs nothing and a stale lock is worse than no lock.
