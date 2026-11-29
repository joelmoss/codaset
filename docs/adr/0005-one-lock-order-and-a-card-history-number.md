# 5. One lock order for every card write, and a history number for Undo

Date: 2026-11-29

## Status

Accepted

## Context

Commands that write cards (ADR 0003) grew their locking and their staleness checks one at a time.
Review of PR #91 kept finding the gaps between them, round after round:

- **Locks.** Card::Move, Card::Relocate, Card::Undo and Workflows::DeleteStatus lock the statuses
  they touch before the card, but the bulk moves — archiving a workflow, removing one from a
  project, accepting a linked copy's update, syncing a template — lock only the workflow or project
  and then each card. They can strand a card on an archived status or workflow, overwrite a move
  made meanwhile, and deadlock against an ordinary move or against each other.
- **Undo.** Whether an Undo is stale was decided per action: a move by its transition id, a
  relocation by its transition and the card's current project, a close or reopen by its transition.
  Close, reopen and a project-only relocation write no transition, so an old Undo could overwrite a
  later close, reopen or relocation (a card relocated A→B→C→B still accepted an old "back to A"),
  while a close's Undo was refused after any system move. The undo token was also built after the
  command committed, from a fresh read, so it could name somebody else's later move.

An independent design review traced each interleaving and recommended replacing both with one rule
each, rather than patching another case.

## Decision

**One lock order for every write that moves a card:** workflow → project → statuses, in id order →
cards, in id order. One primitive takes them, and it is the only way to write a transition. Card
commands lock the source and destination statuses; bulk moves lock every status of the workflows
involved up front, then walk the cards in id order, re-checking that each is still where they
expect before moving it.

**One history number per card for Undo.** `cards.history_seq` is incremented, under the card lock,
on every transition (a person's or the system's) and every close, reopen or relocation. Reorders,
edits and assigning do not change it. Each command returns the number it left the card at; the
undo token carries that, and Undo is accepted only while the card's number is unchanged. It
replaces the per-action checks (`transition_id`, `moved_project_id`).

## Considered options

Rails optimistic locking (`lock_version`) was rejected: it changes on any save of the card row —
a reorder, an edit, an assignment — refusing undos nobody would call stale, and it does not change
on a system move, which writes a transition without saving the card.

Keeping per-action checks and fixing each gap was rejected: every new writer of a field needed a
new check, which is how the gaps kept appearing.

## Consequences

An Undo becomes stale whenever anything in the card's history has happened since — including a
system move such as a status deletion — but survives a teammate reordering or editing the card.

Bulk moves hold more locks for longer: every status of the workflows involved, for the length of
the move. They are rare, admin-only actions; ordinary moves into the same columns wait for them.
