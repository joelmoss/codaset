# 4. Workflows replace pipelines and lanes, and are shared within and across organisations

Date: 2026-11-28

## Status

Accepted. Supersedes ADR 0001 and ADR 0002.

Amended 2026-11-29: a linked copy cannot change its sharing while linked, so it is never offered to
anyone else and copying a linked copy no longer happens in the app. The decision below that copying
one links to its original source is kept as written but has nothing left to apply to; copying a
detached workflow, which may be shared, still links to the detached one.

## Context

A card's position was a project-owned pipeline plus one of five fixed lanes, with triage meaning
"no pipeline". That cannot express a support desk with two kinds of waiting, a sales pipeline whose
steps are the statuses, or an approval that only some people may give. The prototype on the
`prototype/customisable-workflows` branch tested one model against nine real workflows, and it held.

Codaset has no users and no production data, so this is a replacement, not a migration.

## Decision

- **Position is a status.** A card's position is one status in a workflow. Triage is an ordinary
  status in the Triage category, not the absence of a pipeline. Lanes and pipelines are retired.
- **Every status has one of five fixed categories**: Triage, Not started, In progress, Waiting,
  Done. The category is how Codaset understands a status whatever it is called.
- **Statuses can be grouped into stages.** A stage is optional and only groups; it is not a
  position.
- **Closing stays independent of status.** Each workflow defines its own outcomes, each marked as a
  success or not, replacing the fixed close reasons.
- **Workflows are owned by an organisation.** A personal workflow is one owned by a user's personal
  organisation, so organisations remain the only owners.
- **A project can use several workflows.** Each card is on exactly one, implied by its status, and
  the project has a default workflow for new cards. Card type gates nothing.
- **Within its owning organisation, a workflow is shared live**: every project that uses it sees an
  edit at once.
- **Another organisation uses a workflow through a linked copy**: its own copy, which records its
  source. Changes to the source are offered to it as updates, with a preview of where its cards
  will go; it can accept an update or detach and edit freely.
- **A card is always on one of its project's workflows.** Moving a card to a project that does not
  use its workflow means picking one of that project's workflows and a status in it, preselected by
  category. A card with no project is on one of its organisation's workflows, starting on the
  organisation's default workflow.
- **A board shows one workflow**, for one project or across every project in the organisation that
  uses it. A project's overview shows all its cards in five columns, one per category.
- **Status order is free.** The workflow's editor sets the left-to-right order; the category drives
  behaviour, not position on the board.
- **Roles belong to the workflow.** A workflow defines roles such as Legal or Approver, and each
  organisation that uses it decides which of its members hold each one. A status can admit cards
  only from certain roles, or only once a card has an assignee.
- **Movement is free by default.** A workflow can restrict it to a list of allowed moves.
- **A status can limit how many cards it holds**, and the limit either warns or blocks. A status can
  also close every card that arrives in it, with one of the workflow's outcomes.
- **Statuses and workflows are archived, never destroyed**, after their cards move to a destination
  the person deleting them picks, so history keeps their names.
- **A linked copy cannot be edited while linked**, except for what is naturally per organisation:
  who holds each role, and status colours. Any other edit means detaching first.
- **A workflow's sharing is private by default.** It can be shared with the organisations its
  members belong to, which is how a personal workflow reaches the organisations a user works in, or
  made public in a gallery. Anyone in both organisations can make a linked copy.
- **Membership gains an admin level.** Admins manage workflows, role holders and linked-copy
  updates; an organisation setting can open that to every member. In a personal organisation the
  user is always the admin.
- **Done statuses are final or not.** A card in a final status has finished the workflow. Advance
  goes to the next status in board order that is not Triage or Waiting and that the card may move
  to. Pause moves an In progress card to a Waiting status, and Resume returns it to the In progress
  status it was paused from.
- **Each status has one card order**, shared by every board that shows it.
- **A project always uses at least one workflow.** When it stops using one, cards on it move first,
  with a preview of where each lands.
- **A card limit counts one project's cards.** Cards with no project count as their own group, and
  the organisation-wide board shows counts without a limit.
- **Templates are public workflows owned by Codaset**, used through linked copies like any other, so
  improvements to a template are offered to everyone using it. A personal organisation starts with
  Simple to-do; a new organisation picks from the gallery, with Team kanban preselected.
- **Every change to a workflow is recorded**, with who and when. A linked copy records which version
  of its source it is at.
- **Undo runs the opposite command.** History keeps both the action and its undo, and an undo passes
  the same rules as any other action.
- **Statuses have entry rules only.** Allowed moves already decide where a card can go next.
- **A status's category can change while cards are in it**, with a warning giving the count; it
  moves nothing.
- **Copying a linked copy links to its original source**, so an update reaches every copy directly.
  Copying a detached workflow links to the detached one.
- **A linked copy outlives its source.** If the source is archived, made private or its
  organisation deleted, the copy keeps working unchanged and stops being offered updates; its admins
  can detach whenever they like.

The API, MCP server and CLI are a separate design. This decision only requires that they write
through the same commands as the web app (ADR 0003).

## Considered options

Sharing a workflow live across organisations was rejected. Whoever edits a workflow must decide
where cards go when a status they occupy is deleted, and an editor in one organisation cannot see
another organisation's cards. A plain copy was rejected because the source's later improvements
would never reach the copy.

Roles defined by the organisation were rejected: a linked copy in another organisation would
name roles that do not exist there. Defining them on the workflow lets them travel with it, and
leaves who holds them to each organisation.

Per-card-type workflows were removed in commit 49ae11f because changing a card's type stranded it.
Several workflows per project brings back several workflows without that trap: the workflow belongs
to the card, chosen explicitly, and changing its type moves nothing.

## Consequences

A position is whole by construction, which is why ADR 0001's question disappears, and the
pipeline-move surface ADR 0002 waited for no longer exists.

For the first time, something crosses between organisations. Only the linked copy's record of its
source does; cards, transitions and the copy itself stay inside the organisation that owns them.
