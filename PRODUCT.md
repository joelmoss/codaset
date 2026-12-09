# Product

<!-- impeccable:product-schema 1 -->

This repository serves **Codaset**, a web app for tracking software work, a Develop with Style
product (developwithstyle.com). Workroom's website lives at workroom.computer, built from the
workroom repo; the old `/workroom` URLs here redirect to it.

## Platform

web

## Users

- **Codaset:** small software teams tracking their work through their own pipelines (for example
  plan → dev → qa → deploy), working on the same projects at the same time.

## Product Purpose

- **Codaset** gives a team one place where each piece of work (a card) sits in exactly one
  position, a pipeline plus a lane, and moves through the team's own sequence of stages, with
  every move recorded. Success: the team can see where everything is, and how it got there,
  without asking.

## Positioning

- **Codaset:** lanes are fixed (`triage`, `todo`, `doing`, `done`, `paused`), so `doing` means the
  same thing in every project, while pipelines are per-project data each team shapes. Position is
  always whole (a pipeline and a lane, or triage), state is an append-only audit trail of
  transitions, and closing a card is separate from where it sits. Changes appear live for
  everyone looking at the same page.

## Operating Context

- Codaset is used in a browser, often by several teammates on the same board or card at once;
  real-time sync and advisory edit markers (locks) exist for that.
- Sign-in is passwordless (magic link or 6-digit code). Every user has a personal organisation and
  can belong to others; projects, pipelines and boards live in organisations.

## Capabilities and Constraints

- Codaset is in development: the authenticated app is behind the `WIP` flag, and production
  serves only the public pages.
- Codaset terminology is fixed in `CONTEXT.md` and `WORKFLOW.md` (position, lane, pipeline,
  triage, transition, closing, signal, fragment, lock); use those words as defined there.

## Brand Commitments

- Names: **Codaset**, **Develop with Style**.
- Assets: the Codaset mark (`public/images/mark.svg`), a hand of three cards, and its palette:
  Forest, Mint, Cream, Mist and Fern (see `DESIGN.md`).
- Voice: utility language. Say what happened and the one next step; never claim more than is
  true.

## Evidence on Hand

- Real: none supplied yet.
- Absent: no testimonials, customer names, usage figures, GitHub statistics or a named licence are
  approved for use. Pages must not show or imply any until supplied.

## Product Principles

1. One meaning per word: a term means the same thing in every project and on every page.
2. History is kept, not overwritten: moves are recorded, nothing is terminal, and reopening
   restores what was there.
3. Everyone sees the same truth live, rendered for them.
4. Claim only what is real: features shown, nothing invented.
