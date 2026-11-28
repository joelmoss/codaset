# Context

The domain vocabulary for this codebase. One entry per term that means something specific here, or
that collides with a word used elsewhere for something else. `WORKFLOW.md` explains how the card
workflow behaves; this file says what the words mean.

## Workflows

Decided in ADR 0004 and not yet built. These terms replace **Lane** and **Pipeline** below, which
stay until the code changes.

**Workflow**:
A named set of statuses a card moves through, with the outcomes it can be closed with. Owned by one
organisation; a personal workflow is one owned by a user's personal organisation.
_Avoid_: process, board, pipeline

**Status**:
A named place in a workflow where a card sits. A card's status is its position.
_Avoid_: lane, state, column (a column is how a status appears on the board)

**Category**:
One of five fixed kinds every status belongs to: Triage, Not started, In progress, Waiting or Done.
It is how Codaset understands a status whatever the status is called.
_Avoid_: status type, state, lane

**Stage**:
An optional named group of statuses within a workflow, such as Plan, Build or Release. A stage
groups; it is never a position.
_Avoid_: pipeline, phase

**Outcome**:
Why a card was closed, as defined by its workflow, marked as a success or not.
_Avoid_: close reason, resolution

**Default workflow**:
The workflow a new card starts on unless someone picks another. Each project has one, and so does
each organisation, for cards with no project. A project can use several workflows; each card is on
exactly one of them.

**Linked copy**:
An organisation's own copy of a workflow owned by a different organisation, which still records
that source. Changes to the source are offered to it as updates; detaching ends the link. A copy of
a linked copy links to the original source, and a linked copy keeps working if its source goes
away.
_Avoid_: fork, mirror, subscription

**Role**:
A named responsibility a workflow defines, such as Legal or Approver. Each organisation using the
workflow decides which of its members hold it.
_Avoid_: permission, group, team

**Movement**:
Whether a workflow lets a card move between any two statuses (free) or only along its allowed moves
(restricted).

**Card limit**:
The most cards of one project a status is meant to hold. Each limit either warns or blocks when a
move would exceed it.
_Avoid_: WIP limit, cap

**Board**:
One workflow's statuses shown as columns, for one project or for every project in the organisation
that uses it.
_Avoid_: kanban, view

**Overview**:
All of a project's cards in five columns, one per category, whatever workflow each card is on.

**Archived**:
Deleted from use but kept, so history can still name it. Statuses and workflows are archived,
never destroyed.

**Final status**:
A Done status that means the card has finished the workflow. A workflow can have Done statuses that
are not final, such as the Done at the end of a stage.
_Avoid_: terminal, end state

**Finished**:
In a final status and not closed. Finishing is not closing: a finished card is offered closing.

**Advance**:
Moving a card on to the next status in board order that is not Triage or Waiting and that it may
move to.
_Avoid_: progress, next

**Pause**:
Moving an In progress card to a Waiting status.
_Avoid_: block, hold

**Resume**:
Returning a Waiting card to the In progress status it was paused from.

**Detach**:
Ending a linked copy's link to its source, after which it is an ordinary workflow its organisation
can edit freely.

**Sharing**:
Who may make a linked copy of a workflow: nobody outside its organisation (private), the
organisations its members belong to, or anyone (public).

**Template**:
A public workflow Codaset owns, used through a linked copy like any other workflow.
_Avoid_: preset, blueprint

**Entry rule**:
A condition a status sets on cards moving into it: only certain roles may move them, or the card
needs an assignee first. Statuses have no rules for leaving.

**Admin**:
An organisation member who manages its workflows, their role holders and linked-copy updates.
_Avoid_: owner, manager

## Position

Retiring: under ADR 0004 a card's position is its **Status**. Until then:

A card's place in the workflow: a **pipeline** plus a **lane**, or **triage**. Nothing else. It is
stored on the card's most recent `transitions` row as `pipeline_id` + `to_state`, never on the
card row itself — see `ModelConcerns::Stateful`.

A Position is always whole. There is no such thing as a position with a pipeline and no lane, or a
lane and no pipeline: `triage` is the one lane that has no pipeline, and it has no pipeline in both
directions. A card in any other lane always has a pipeline.

Not to be confused with **board position** or a **pipeline's position**, both below. When the word
"position" appears alone in this codebase it means this one.

## Lane

Retiring: replaced by **Status** and **Category** (ADR 0004). Until then:

One of five fixed states a card can be in: `triage`, `todo`, `doing`, `done`, `paused`. Not
customisable, so `doing` means the same thing in every project. Four of them (`todo`, `doing`,
`paused`, `done`) render as board columns; `triage` has its own tab, because a triage card is by
definition not in the pipeline the board is showing.

## Pipeline

Retiring: the grouping idea becomes **Stage** (ADR 0004). Until then:

A named stage a project owns, ordered within that project. Pipelines are rows, not code, so each
project shapes its own sequence. Half of a [Position](#position).

## Triage

Changing: under ADR 0004 triage is an ordinary status in the Triage category. Until then:

The absence of a pipeline, expressed as a lane. A card is in triage when it has no transition row
at all (it has never moved) or when its most recent transition names no pipeline. Both shapes mean
the same thing, which is why querying for triage cards is an anti-join rather than an ordinary one.

## Board position

A card's *ordinal within its lane* — the `cards.board_position` integer that decides what order
cards stack in a board column. Unrelated to [Position](#position) despite the name, and written to
the card row rather than to a transition.

## Pipeline position

Retiring with **Pipeline**. Until then:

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
and reopening restores them exactly. Under ADR 0004 a closed card keeps its status, and the reason
it was closed is an **Outcome**. Nothing in the workflow is terminal — closing is what says a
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
