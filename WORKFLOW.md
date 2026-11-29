# Workflow

A card's position is one **status** of the **workflow** it is on. `CONTEXT.md` defines the words and
`docs/adr/0004-workflows-replace-pipelines-and-lanes.md` records why; this file says how it behaves.

## Statuses and categories

A workflow is an ordered list of statuses, optionally grouped into stages. Every status has one of
five fixed categories, the same everywhere:

```
  Triage   Not started   In progress   Waiting   Done
```

The category is how Codaset understands a status whatever it is called: it picks the Triage tab's
cards, the Overview's columns, what Advance, Pause and Resume do, and where a card lands when it
changes workflow. It does not decide where a status sits on the board. That order is the
workflow's own, set in its editor, and a stage only groups statuses that sit side by side.

* A card is always in exactly one status. Triage is an ordinary status in the Triage category, not
  the absence of one, and a new card starts in the first status of its workflow.
* Nothing is terminal. A card in a Done status can still be moved, and a Done status is **final**
  only when it means the card has finished the workflow.
* A card in a final status and not closed is **finished**. The card page offers to close it, and
  never closes it for you.
* Changing a status's category moves nothing, so a warning gives the count of cards in it.

## Workflows, projects and cards

A workflow belongs to one organisation, and every project that uses it sees an edit at once. A
project uses one or more workflows and always at least one, with one as its default; each
organisation has a default for cards with no project. A card is on exactly one workflow, implied by
its status, and picks it when it is created. **Card type gates nothing**: `bug`, `feature` and
`chore` are a label and a filter.

**Relocating** a card changes its project, its workflow or both. A card is always on one of its
project's workflows, so moving it to a project that does not use its workflow asks which of that
project's workflows it goes to and which status it lands in, preselected from its current one by
category: the first status of the same category, else the nearest. The page previews where it lands
before anything is written. A closed card may change project but not workflow.

When a workflow stops being used, its cards move first, with the same preview, and each lands the
same way:

* A project removing a workflow moves the cards it had on it to another of its workflows.
* Archiving a workflow moves every card on it to another one.
* Deleting a status archives it after its cards move to the status the person picks.

Statuses, outcomes, roles and workflows are never destroyed, because history names them. An
archived workflow or status is invisible everywhere except in the history that passed through it.

## Moving a card

Movement is free by default: any status reaches any other. A workflow can restrict it to a list of
**allowed moves**. Either way, a person's move is checked in one place, on the server, and the first
rule it breaks is the reason shown:

1. The destination exists, is live, and is not where the card already is; the card is not closed.
2. Restricted movement: the move is one the workflow allows.
3. Entry rules on the destination: the person holds one of its roles, if it names any, and the card
   has an assignee, if it requires one. Statuses have rules for entering only, never for leaving.
4. The destination's card limit. A limit counts one project's open cards, and cards with no project
   count as their own group. Past it, the move either goes ahead with a warning or is refused,
   whichever the limit is set to.

The board and the card panel draw those same answers, so a refused drop never sends a request and a
refused button says why. A status's roles are held by members of the organisation that owns the
workflow, and a status with no live roles admits anybody.

From the card page a person can also:

* **Advance** to the next status in board order that is not Triage or Waiting and that the card
  may move to. When the card may move to none of them, Advance is still shown, disabled, with the
  nearest one's reason beside it, rather than hidden, so the person learns what stands in the way.
* **Pause** an In progress card into a Waiting status, one button for each, and **Resume** it back
  to the In progress status it was paused from. Resume stands in for Advance while there is one.
* **Move to** any live status.

System moves, such as a deleted status draining its cards or a project change, never consult these
rules and never close a card, because nobody chose the destination.

Creating a card is not a move either. A new card enters its status even past the status's card
limit, blocking or not, and the person is warned as a move past a warning limit would warn them. A
card whose status or workflow was removed while it was being created is refused, so it can't land
where no board shows it.

## Card order

Each status has one order, shared by every board that shows it, so a reorder on the organisation-wide
board is the order on each project's board.

Drag cards within a column or above or below another card in a different one. The insertion line
shows where the card will land. Order is saved on the card and shared by everyone viewing the board;
reordering within a column adds no history. A column the card cannot legally reach is not a drop
target at all: the browser shows the not-allowed cursor rather than accepting the drop and snapping
it back.

Each column shows its first 50 cards. Drops are relative to the card shown by the insertion line,
including when additional cards are hidden below it. Failed saves restore the original position; a
stalled request is cancelled after 15 seconds so dragging can resume. The board then reloads the
saved order from the server, preserving any move that committed before its response failed.

## Boards, the Overview and Triage

A **board** shows one workflow, one column for each live status, for one project or across every
project in the organisation that uses it. A project with several workflows has a board for each,
with a switcher. Closed cards are not on a board. The across-organisation board shows card counts
but no limits.

The **Overview** shows a project's open cards in five columns, one for each category, whatever
workflow each is on. The **Triage** tab on the dashboard, organisation and project pages lists the
open cards whose status is in the Triage category, whatever workflow they are on. Like a board, it
leaves closed cards out.

## Closing

Orthogonal to position, and the only thing that means "finished with". Closing records one of the
workflow's **outcomes**, each marked as a success or not. A closed card keeps its status, cannot be
moved, and reopening restores it exactly as it was.

A status can close every card a person moves into it with one of the workflow's outcomes. The close
and the move commit together and the history says it was on arrival.

## Who may change a workflow

Admins manage an organisation's workflows, who holds their roles, and updates to linked copies; an
organisation setting can open that to every member. In a personal organisation the user is always
the admin. Everyone else sees a workflow read-only. Every change to a workflow is recorded with who
made it and when.

## Sharing and linked copies

A workflow is private by default. It can be shared with the organisations its members belong to, or
made public. Another organisation uses it through a **linked copy**: its own copy, which cannot be
edited while linked except for who holds each role and its status colours. Changes to the source are
offered to the copy as updates, previewed with where its cards will go, and accepted or ignored;
detaching ends the link, after which the copy edits freely.

A copy of a linked copy links to the original source. A linked copy keeps working if its source is
archived, made private or deleted, and stops being offered updates. **Templates** are public
workflows Codaset owns, used the same way. A personal organisation starts with Simple to-do, and a
new organisation picks a template from the gallery. A template's definition lives in code; each
deploy runs `bin/rails workflows:sync_templates`, which applies a changed definition as a new
version that every linked copy is offered.

**New workflow** makes a blank one — a status per category and one success outcome — and
**Duplicate** makes an independent copy of a workflow in its own organisation, with no source and
no role holders.

## Undo and history

A card's history is its moves, closes and reopens, and its relocations, in order. **Undo** is
offered after a move, a relocation, a close or a reopen, and runs the opposite command: the same
rules apply, so an undo that has become illegal is refused with the rules' own reason. History
keeps both the action and its undo.

Whether an undo is stale is one rule, the same for every action (ADR 0005). Each card has a
**history number**, one more for every transition — a person's move or the system's (a status
deleted, a workflow archived or switched, a linked copy's update accepted, a template synced) — and
for every close, reopen or relocation. The action's command answers the number it left the card at,
and the undo carries it: an undo runs only while the card's number is unchanged, and is refused as
stale otherwise. So anything that has happened in the card's history since — including the undo
itself, sent twice — makes it stale, while a teammate reordering the card, editing it or assigning
it does not.

## Where each part lives

| | |
| --- | --- |
| A card's position, its workflow, closing | `app/models/card.rb` |
| Workflows, statuses, stages, outcomes, roles | `app/models/workflow.rb`, `status.rb`, `stage.rb`, `outcome.rb`, `role.rb` |
| Allowed moves, entry rules, card limits | `app/models/workflow/rules.rb`, `allowed_move.rb`, `status_role.rb` |
| What the card panel offers and refuses | `app/models/card/actions.rb` |
| Moves, closes, reopens, relocations, undo | `app/commands/card/` |
| Editing a workflow | `app/commands/workflows/`, `app/controllers/workflow_edits_controller.rb` |
| Projects using workflows | `app/models/project_workflow.rb`, `app/commands/projects/` |
| Switching cards off a workflow | `app/models/workflow/switch.rb` |
| Templates, linked copies and their updates | `app/models/workflow/template.rb`, `update.rb`, `app/controllers/linked_copies_controller.rb` |
| Admins and who manages workflows | `app/models/organisation.rb`, `app/commands/organisations/` |
| History | `app/models/transition.rb`, `card_event.rb`, `workflow_event.rb` |
| The event-sourced state machine | `app/models/concerns/stateful.rb` |
| The board, the Overview, the card panel | `app/controllers/cards_controller.rb`, `projects_controller.rb`, `app/components/kanban/board/` |
