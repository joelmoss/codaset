# 1. Position is always whole

Date: 2026-09-18

## Status

Superseded by ADR 0004: a position is now a single status, so it is whole by construction.

## Context

A card's position is a pipeline plus a lane, or triage (see `CONTEXT.md`). Five call sites
independently hand-wrote the same `transitions.most_recent` join to ask a position question, but
they were not all asking the *same shape* of question:

- `CardsController#kanban_columns_for`, `Card#move_on_board` and `ControllerConcerns::CardTabs`
  ask about a pipeline **and** a lane.
- `Pipeline#cards_here` and `Pipeline.card_counts_for` ask about a pipeline, **any** lane.

When introducing a `Card::Position` value to own the pair, the obvious move is to let it express
both — a nil lane meaning "any lane" — so that one interface answers all five.

## Decision

`Card::Position` is always whole: a pipeline and a lane, or triage. It cannot express a partial
position. The pipeline-scoped queries stay on `Pipeline`, and both `Pipeline` and `Card.at`
delegate to a shared scope on `Transition` so the join itself lives in one place.

## Consequences

The point of the value is that holding one tells you where a card is without inspecting it. A
`lane: nil` case reintroduces exactly what the value was built to remove — a Position you have to
interrogate before you know what it means — and puts it one typo away from the triage case, which
is *also* a pipeline-less position but means something entirely different.

The cost is that "cards at a position" and "cards in a pipeline" remain two interfaces rather than
one. That is the right count: they are two questions. What they share is the join, and the join is
what got unified.

If a third kind of partial position ever appears — "cards in this lane across every pipeline", say
— revisit this. One more caller would not change the answer; a *pattern* of partial queries would.
