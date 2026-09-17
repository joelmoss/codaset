# Workflow

A card's position is two things: which **pipeline** it is in, and which **lane** of that pipeline.

## Lanes (fixed)

Not customisable. The same five everywhere, so `doing` means the same thing in every project.

```
  triage ──▶ todo ──▶ doing ──▶ done      Arrows are the recommended progression that
    ▲         ▲         │  ▲      │       "Advance" follows. Movement between these four
    └─────────┴─────────┴──┼──────┘       is otherwise free, including backwards.
                           │
                           ▼
                        paused            Only from doing. Only back to doing.
```

* `triage` means **no pipeline**. It is the only lane without one, and the invariant holds both
  ways: a card in any other lane has a pipeline, and a card with no pipeline is in triage.
* Nothing is terminal. A card at `done` in the last pipeline can still be moved.

## Pipelines (data, owned by a project)

Each project owns an ordered list, created from the built-in set and editable from
`/organisations/:id/projects/:id/pipelines`:

```
  plan  ──▶  dev  ──▶  qa  ──▶  deploy:staging  ──▶  deploy:production
```

Cards in a project may enter any of its pipelines. **Card type does not gate this** — `bug`,
`feature` and `chore` are a label and a filter, nothing more. A card with no project uses the
system set (`project_id IS NULL`), which is not editable.

## Card order

Drag cards within a lane or above/below another card in a different lane. The insertion line shows
where the card will land. Order is saved on the card and shared by everyone viewing the board;
reordering within a lane does not add a workflow transition. Lane changes still follow the
graph, and a column the card cannot legally reach is not a drop target at all — the browser
shows the not-allowed cursor rather than accepting the drop and snapping it back.
Each lane shows its first 50 cards. Drops are relative to the card shown by the insertion line,
including when additional cards are hidden below it. Failed saves restore the original position;
a stalled request is cancelled after 15 seconds so dragging can resume. The board then reloads
the saved order from the server, preserving any move that committed before its response failed.

## Closing

Orthogonal to position, and the only thing that means "finished". A closed card keeps its pipeline
and lane, and reopening restores them exactly. Reasons: `duplicate`, `unplanned`, `complete`.

## Deleting a pipeline

Always drains its cards back to `triage` first, then archives it. The row is never destroyed —
history rows reference it, and destroying one would blank its name out of every timeline that
passed through it. An archived pipeline with no cards is invisible everywhere.

## Where each part lives

| | |
| --- | --- |
| Lanes, the graph, the position API | `app/models/card.rb` |
| Pipelines, archival, draining | `app/models/pipeline.rb` |
| The two-dimensional transition machinery | `app/models/concerns/stateful.rb` |
| The board | `app/controllers/cards_controller.rb`, `app/components/kanban/board/` |
