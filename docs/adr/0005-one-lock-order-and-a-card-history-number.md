# 5. One lock order and a card history number

Accepted. Ordinary moves and bulk changes can deadlock if one holds a card while waiting for a
column the other holds. Take workflows, projects, statuses, then cards, in ID order at each level.
Lock both ends of a move. Bulk changes lock all affected statuses before walking cards. Recheck
membership in the affected set under lock: a concurrent relocation might have kept the status.
Renumbering siblings relies on every writer holding the column lock.
A command that locks several cards, such as a parent and its children, takes the statuses they
stand in first: a drop renumbers its column holding only the column, so the two would deadlock.

Dependencies between cards may not form a loop, and two links with no card in common can close one
between them. So adding a dependency takes one lock for the whole organisation, before every other
lock. It is an advisory lock, because the organisation's own row is written by commands that already
hold a workflow. Removing a dependency can't form a loop and doesn't take it.

An optimistic row version would invalidate Undo after harmless edits and miss transitions that
don't save the card row. Instead capture the history number under lock. Moves (including system
moves), closes, reopens and relocations invalidate older undo tokens. Reorders, edits and
assignments do not. Undo adds history rather than erasing it.

The number says nothing about links between cards, which are no part of a card's position, and
advancing it for one would throw away the Undo of a move. An Undo of a link compares the link
instead: its token counts the entries about that link in the card's activity, which only grows, and
it runs only while the count is unchanged. Comparing the parent alone would miss a card moved away
and back, and comparing entries by time would trust every server's clock. The child's place is kept as the siblings it stood between, because numbers change as others
join, leave and are reordered.
