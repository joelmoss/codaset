# 2. Position writes stay with Stateful until a second caller exists

Date: 2026-09-18

## Status

Superseded by ADR 0004: pipelines are retired, so the pipeline-move surface this waited for will not exist.

## Context

Introducing `Card::Position` raises the obvious follow-on: should the value also own *moving* a
card — absorbing `Card#pipeline_id=`, the `@pending_state` / `@pending_pipeline_id` /
`@pipeline_assigned` bookkeeping, and `Stateful`'s `transition_attributes` seam behind a single
`move_to(position)` call?

There is real evidence the write path is fragile. `Card#pipeline_id=` carried a line
(`@pipeline_id ||= current_state`) assigning an ivar nothing in the codebase read, where its own
comment said it queued the lane. The consequence: `card.pipeline_id = other; card.save!` wrote no
transition and moved nothing. It survived because the only caller — the hidden-input pair in
`Views::Cards::Show` — always posts `card[state]` alongside `card[pipeline_id]`, setting
`@pending_state` by the other route. Three ivars across two files, and a defect that stayed
invisible because the single caller compensated for it.

The `TODOS.md` entry for the pipeline-move surface says the model side "already exist[s] to serve
this; it is UI work, not model work". That claim was false, and it is the shape of the risk: not
that one planned feature would certainly have tripped over it, but that the write path's contract
was being relied on in writing while quietly not holding.

That is an argument for deepening. It is not yet an argument for deepening *now*.

## Decision

`Card::Position` owns the pair and the read queries. Moving a card stays with `Stateful` and the
attributes API. The write-side interface is deferred until the pipeline-move surface described in
`TODOS.md` ("A surface for moving a card backwards or sideways between pipelines") exists.

The defect above is fixed separately and immediately, on its own commit, so the trap does not
survive the wait.

## Consequences

One caller is a hypothetical seam; two is a real one. Today the hidden-input pair is the only thing
that moves a card by position, and an interface designed against a single example tends to come out
shaped like that example. The pipeline-move surface is a genuinely different caller — it moves
backwards and sideways, which the Advance affordance never does — and designing against both at
once is what makes the interface worth having.

The cost of waiting is that the three-ivar bookkeeping stays in place, and anyone reading
`Card#pipeline_id=` still has to hold `Stateful`'s pending machinery in their head to understand
it. With the defect fixed and a test pinning the pipeline-only move, that is a legibility cost
rather than a correctness one.

Revisit when the pipeline-move surface is built — that is the trigger, not a date.
