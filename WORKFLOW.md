# How a card moves

The [vocabulary](GLOSSARY.md) distinguishes position, ordering and closure. A workflow board
shows one workflow in the team's chosen status order. A project's Overview combines its workflows
by category. On the personal dashboard, Board groups the current results by category across
projects and workflows, including cards without a project. Neither category order nor status
names tell you which step comes next.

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

## Closing a parent

If a parent has open children, show them and ask for confirmation before closing the parent.
Closing the parent leaves its children unchanged. Closing the last open child leaves the parent
open if it was open.

## What counts

Cards share a column order across projects. A limit instead counts open cards in one project
at that status. Cards without a project count together. A warning still allows a move. A blocking
limit prevents a move but doesn't prevent filing a new card. System moves preserve work when a
status disappears; they aren't a person's choice to enter a status and should never auto-close it.
