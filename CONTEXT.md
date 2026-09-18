# Context

The domain vocabulary for this codebase. One entry per term that means something specific here, or
that collides with a word used elsewhere for something else. `WORKFLOW.md` explains how the card
workflow behaves; this file says what the words mean.

## Position

A card's place in the workflow: a **pipeline** plus a **lane**, or **triage**. Nothing else. It is
stored on the card's most recent `transitions` row as `pipeline_id` + `to_state`, never on the
card row itself — see `ModelConcerns::Stateful`.

A Position is always whole. There is no such thing as a position with a pipeline and no lane, or a
lane and no pipeline: `triage` is the one lane that has no pipeline, and it has no pipeline in both
directions. A card in any other lane always has a pipeline.

Not to be confused with **board position** or a **pipeline's position**, both below. When the word
"position" appears alone in this codebase it means this one.

## Lane

One of five fixed states a card can be in: `triage`, `todo`, `doing`, `done`, `paused`. Not
customisable, so `doing` means the same thing in every project. Four of them (`todo`, `doing`,
`paused`, `done`) render as board columns; `triage` has its own tab, because a triage card is by
definition not in the pipeline the board is showing.

## Pipeline

A named stage a project owns, ordered within that project. Pipelines are rows, not code, so each
project shapes its own sequence. Half of a [Position](#position).

## Triage

The absence of a pipeline, expressed as a lane. A card is in triage when it has no transition row
at all (it has never moved) or when its most recent transition names no pipeline. Both shapes mean
the same thing, which is why querying for triage cards is an anti-join rather than an ordinary one.

## Board position

A card's *ordinal within its lane* — the `cards.board_position` integer that decides what order
cards stack in a board column. Unrelated to [Position](#position) despite the name, and written to
the card row rather than to a transition.

## Pipeline position

A pipeline's *ordinal within its project* — the `pipelines.position` integer that decides the order
pipelines appear in. Also unrelated to [Position](#position).

## Transition

One row recording a move: the lane moved to, the pipeline moved into, when, and by whom. The row
flagged `most_recent: true` defines where a card is now. Rows are appended, never updated, so the
table is the audit trail. Superseded rows are marked `most_recent: NULL` rather than `false` —
which matters when writing queries, because `where(most_recent: true)` silently excludes cards that
have never transitioned at all.

## Closing

Finishing a card. Orthogonal to [Position](#position): a closed card keeps its pipeline and lane,
and reopening restores them exactly. Nothing in the workflow is terminal — closing is what says a
card is done, not reaching a particular lane.

## Signal

What a write broadcasts to connected browsers: "stream X is now at id Y", a few dozen bytes. Never
rendered HTML. Clients refetch their own HTML from the ordinary controller action, which is what
keeps viewer-dependent rendering correct. See `docs/realtime-sync-plan.md`.

## Fragment

The HTML a client refetches for itself after a signal — the same action, rendering the same view,
from the same query string, with `sync_fragment=1`. Not a separate endpoint, deliberately: a second
definition of what a page shows would drift from the first.

## Lock

An advisory marker saying somebody else is editing a field. Advisory in the strict sense — no
controller consults one, nothing is disabled, and the marker sits on the label rather than the
control so it cannot read as "you may not type here".
