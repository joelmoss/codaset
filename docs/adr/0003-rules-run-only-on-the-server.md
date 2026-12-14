# 3. Workflow rules run only on the server, and each card's moves are rendered into the page

Date: 2026-11-28

## Status

Accepted

## Context

Customisable workflows bring rules a move must pass: restricted movement between statuses, roles
that may move cards into a status, an assignee required first, and so on. The board must refuse a
forbidden drag instantly and say why, the way the prototype on the `prototype/customisable-workflows`
branch does, and the server must have the final say.

The usual way to get both is to run the same rule engine in the browser and on the server: an SPA
with a sync engine (Zero was the front-runner), or a rules core compiled to every platform. Both
were considered. Codaset stays a server-rendered app on Rails, Phlex and Proscenium instead,
because first-load speed matters more than client-side computation, and an SPA brings more problems
than it solves. Native apps are out of scope for now.

## Decision

The rules exist once, in Ruby. When the server renders a board or a card for a viewer, it also
renders, for each card, the statuses that viewer may move it to and the reason each other status is
refused. The board reads that data to grey out columns and show reasons during a drag, with no
request; the server checks the move again when it arrives.

A write that needs more than a save goes through a command: one object per action (move a card,
close a card, add a status, switch a workflow). That is any write that must check workflow rules,
take locks, record history, or change only some fields of a record others may be editing. Web
forms, the board, the JSON API, MCP and the CLI all call the same commands, and each command
changes only the fields it names. Creating a record, or renaming a simple one such as a project or
an organisation, stays an ordinary controller save.

_Amended 2026-12-14_: this said every write goes through a command. The code never did that for
creates and simple renames, which need none of the above, so the rule now says when a command is
needed.

## Consequences

The browser cannot work out a move the server did not send it. When something on the page changes
what is allowed, such as an assignee added in the card panel making In progress reachable, the page
needs a fresh fragment; the real-time sync design (`docs/realtime-sync-plan.md`) already refetches
fragments, so this adds a trigger rather than a mechanism.

The rendered moves cost page weight in proportion to cards × statuses. Refused statuses are the
minority on most boards, so the page lists refusals rather than permissions.

Because commands change only the fields they name, the stale-form overwrite described in the sync
plan cannot happen through them. `ControllerConcerns::Crud`'s generic `update` stops being a write
path for cards and workflows.

If native or offline clients return to scope, the server-only rule engine is what has to be
revisited first: those clients cannot be sent a pre-computed answer for every move they might make
offline.
