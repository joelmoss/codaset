# Product

<!-- impeccable:product-schema 1 -->

This repository serves two products: **Codaset**, a web app for tracking software work, and the
public website of **Workroom**, a native macOS development environment. Both are Develop with
Style products (developwithstyle.com).

## Platform

web

## Users

- **Codaset:** small software teams tracking their work through their own pipelines (for example
  plan → dev → qa → deploy), working on the same projects at the same time.
- **Workroom site:** developers who run agents, servers and tests in the terminal across several
  projects at once, arriving to decide whether to download Workroom, or to read its docs once they
  have.

## Product Purpose

- **Codaset** gives a team one place where each piece of work (a card) sits in exactly one
  position, a pipeline plus a lane, and moves through the team's own sequence of stages, with
  every move recorded. Success: the team can see where everything is, and how it got there,
  without asking.
- **The Workroom site** (`/workroom`, `/workroom/docs`, `/workroom/download`) explains Workroom,
  gets it downloaded, and teaches it. Success: a visitor understands what Workroom is from the
  first screen and downloads it; a user finds the answer in the docs.

## Positioning

- **Codaset:** lanes are fixed (`triage`, `todo`, `doing`, `done`, `paused`), so `doing` means the
  same thing in every project, while pipelines are per-project data each team shapes. Position is
  always whole (a pipeline and a lane, or triage), state is an append-only audit trail of
  transitions, and closing a card is separate from where it sits. Changes appear live for
  everyone looking at the same page.
- **Workroom:** a native macOS IDE with the terminal at its heart. Every workroom is a separate
  working copy of a project with its own branch, and runs on the Mac, in a container, on a cloud
  machine or over SSH. A small daemon, `workroom serve`, runs on every one of those hosts and holds
  the terminal sessions, as a tmux server does: terminals outlive the app, and on a remote host
  they keep running while the Mac sleeps or is offline, reattaching on their own. Free and open
  source.

## Operating Context

- Codaset is used in a browser, often by several teammates on the same board or card at once;
  real-time sync and advisory edit markers (locks) exist for that.
- Sign-in is passwordless (magic link or 6-digit code). Every user has a personal organisation and
  can belong to others; projects, pipelines and boards live in organisations.
- Workroom visitors are on a Mac (macOS 15+, Apple silicon) and mostly arrive from developer
  channels; the docs are also read from inside Workroom's own links.

## Capabilities and Constraints

- Codaset is in development: the authenticated app is behind the `WIP` flag, and production
  serves only the public pages, the Workroom pages and its docs.
- Codaset terminology is fixed in `CONTEXT.md` and `WORKFLOW.md` (position, lane, pipeline,
  triage, transition, closing, signal, fragment, lock); use those words as defined there.
- The Workroom docs content lives in the workroom repo (`docs-site/`) and is rendered here; the
  download link resolves from Workroom's release feed.
- Open: how Codaset and Workroom relate as products beyond sharing a maker and this codebase.

## Brand Commitments

- Names: **Codaset**, **Workroom**, **Develop with Style**. Workroom pages credit "Workroom by
  Codaset" and carry the Develop with Style wordmark (`developed { with: style; }`).
- Assets: the Codaset mark (`public/images/mark.svg`), Workroom's square logo
  (`public/images/workroom-app-logo.png`) and wordmark (`public/images/workroom-logo.png`).
- Voice: utility language. Say what happened and the one next step; never claim more than is
  true.
- Workroom is free and open source, and pages say so.

## Evidence on Hand

- Real: the Workroom product video and screenshots (`public/images/workroom-*`), the feature list
  on `/workroom`, the docs, and the public GitHub repo (github.com/joelmoss/workroom).
- Absent: no testimonials, customer names, usage figures, GitHub statistics or a named licence are
  approved for use. Pages must not show or imply any until supplied.

## Product Principles

1. One meaning per word: a term means the same thing in every project and on every page.
2. History is kept, not overwritten: moves are recorded, nothing is terminal, and reopening
   restores what was there.
3. Everyone sees the same truth live, rendered for them.
4. Claim only what is real: features shown, nothing invented.
