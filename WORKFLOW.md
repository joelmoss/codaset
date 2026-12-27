# How a card moves

The [vocabulary](GLOSSARY.md) distinguishes position, ordering and closure. A workflow board
shows one workflow in the team's chosen status order. On the personal dashboard and an
organisation's page, Board groups the current results by category across projects and workflows,
including cards without a project. A project's page calls that By category, since a project has
boards of its own. Neither category order nor status names tell you which step comes next.

## What to offer

Advance means “find my next useful step”. Look ahead in board order, skipping Triage, Waiting
and destinations this viewer cannot enter. If all candidates are blocked, explain the nearest
one. If there are no candidates, there is no next step to offer.

Pause offers each Waiting status from In progress. Resume means “return to the step I paused”.
A refusal there deserves an explanation, not a different destination. Fall back to Advance
only if the return destination no longer exists as a live In progress step in this workflow.

Move to shows all live statuses, with the current one marked separately from refusals. A closed
card must be reopened before moving. The [server decides](docs/adr/0003-rules-run-only-on-the-server.md)
for this viewer, including when Undo asks to make the reverse move.

## Parent cards

From a parent, create a child or search for an existing card to add. People can also set a
parent from an eligible card. Changing an existing card's parent leaves its other fields alone.

A new child belongs to the parent's organisation and starts unassigned. Default to the parent's
project, workflow and type, but let the creator change all three. If the selected project
doesn't offer the chosen workflow, use that project's default workflow. Start the child at the
entry status of the selected workflow.

Show children alongside other cards on boards, with a compact reference to the parent.
Include assigned children on the dashboard. Search returns each matching card independently,
whether or not its parent or children also match. Offer a "Hide child cards" filter on boards,
the dashboard and search results. Link each child back to its parent.

Each parent has its own ordered list of children. People can drag children to reorder them
without changing their board positions. The order expresses preference, not a dependency.
When asked to work through a parent, an agent picks the first eligible child in that order.
Append new children at the end. When the last child leaves, hide the progress count.

For agent selection, specify eligible status IDs for each workflow. Skip workflows without a
selection and report them. Skip closed, assigned or blocked children. Check a requested start
as it would apply after assignment, and skip a child already in that status, since there is no
move to make. Claim the selected child only if it is still the first eligible choice. Verify
the claim and recheck the start separately. Never assume Advance means start, since it can lead
straight to Done.

Show progress as the number of closed children out of all children, for example "3 of 5 closed".
Each child counts equally. Count every closure, including cancellation. Update the count as soon
as a child closes or reopens, without changing the parent's status or closing it.

If a parent has open children, show them and ask for confirmation before closing the parent.
Ask before a move or relocation that would close it on arrival, too. Closing the parent leaves
its children unchanged.

Before deleting a parent, show how many children will become standalone cards. Remove only
their link to the parent. Keep their projects, workflows, assignments and history intact.
When someone deletes a child, update the parent's progress to count only the remaining children.

## Blocking dependencies

A card can block several cards and have several blockers. Dependencies can cross projects
within one organisation. Reject any dependency that would create a cycle. A parent and child
relationship does not imply a dependency.

A card is blocked while any blocker is open, even one in a Done status. Closing the last open
blocker unblocks the card regardless of outcome, including cancellation or duplication.
Reopening a blocker blocks the card again. Neither action moves the dependent card.

Show whether a card is blocked separately from its workflow status. Adding or removing a
dependency never moves a card. Let people filter for blocked or unblocked cards in any status.

Before someone starts blocked work, show the open blockers and ask for confirmation.
Autonomous agents must skip blocked cards when selecting work and must not start them.

Starting means entering In progress from another category, including a resume or relocation,
or reopening directly into In progress. Assigning, editing, reordering and moving within
In progress do not count. A new blocker does not pause work already under way.

When an action requires human confirmation, CLI, API and MCP callers receive the reason and a
link to review and complete the action in the signed in web app. A client label or force flag
cannot substitute for that confirmation.

Before deleting a blocker, show which cards would become unblocked. Remove only links to the
deleted card, recalculate blocking and preserve history on surviving cards. Undo never restores
a deleted card.

## Related cards

Use "Related to" to link two cards for context. Show the link on both cards. It has no effect
on progress, workflow, closure or which card an agent picks next.

## Relationship history

Record who added or removed a parent link, dependency or "Related to" link on both cards'
timelines. When a child changes parents, show the change on the child, the former parent and
the new parent. Offer Undo when the change can still be reversed. Omit child reordering and
progress updates from the timeline.

## What counts

Cards share a column order across projects. A limit instead counts open cards in one project
at that status. Cards without a project count together. A warning still allows a move. A blocking
limit prevents a move but doesn't prevent filing a new card. System moves preserve work when a
status disappears; they aren't a person's choice to enter a status and should never auto-close it.
