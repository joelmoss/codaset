---
target: app/views/pages/workroom.rb
total_score: 22
max_score: 32
na_heuristics: 7,10
p0_count: 0
p1_count: 2
target_identity: "file:/Users/joelmoss/dev/codaset/app/views/pages/workroom.rb"
target_fingerprint: "sha256:8e5de86288c019a64493c7cfcfd3ffd4f8768da0e5fc562ca473c37ac3bd20c9"
target_path: /Users/joelmoss/dev/codaset/app/views/pages/workroom.rb
timestamp: 2026-11-16T22-11-23Z
slug: app-views-pages-workroom-rb
---
Method: dual-agent (A: design-review subagent · B: detector/browser subagent)

## Design Health Score
| # | Heuristic | Score | Key Issue |
|---|---|---|---|
| 1 | Visibility of System Status | 3 | Version, size, requirements at the button; pause state exposed; release vs prerelease only at the close |
| 2 | Match System / Real World | 3 | workroom defined early; burn rate, boxd, exe.dev unglossed |
| 3 | User Control and Freedom | 3 | Video pausable; headline moves ~8.6s with no stop |
| 4 | Consistency and Standards | 3 | Header "Download v3.0.0" vs hero "Download for Mac" |
| 5 | Error Prevention | 2 | No gate for Intel or macOS 14 |
| 6 | Recognition Rather Than Recall | 3 | Extras grouped |
| 7 | Flexibility and Efficiency | n/a | Persuade surface |
| 8 | Aesthetic and Minimalist Design | 3 | Clean top; long, repetitive middle |
| 9 | Error Recovery | 2 | No alternative install path |
| 10 | Help and Documentation | n/a | Persuade surface |
| Total | | 22/32 | Good (69%) |

Corrections to Assessment A: the headline settles on EDE, not ADE (observed); the download URL cannot be nil (WorkroomRelease falls back to v3.0.0).

## Design Specificity Verdict
Partly grounded, mostly generic. The dark band is the best moment; the core idea (side-by-side working copies) arrives at features 5-6 of 6. Detector 0 findings (was 9). Smallest text 10.2px in mocks/thumbnails (not flagged). Overlay unavailable (CSP).

## Priority Issues
- [P1] Inventory with one peak; core idea too late. Fix: open "What you get" with the band; demote 01-04. Command: layout.
- [P1] Headline moves ~9s with no stop (WCAG 2.2.2). Fix: one pass under 5s; settle line (EDE vs TDE) is a product call. Command: animate.
- [P2] Mocks and thumbnails read as placeholders (truncated, 10px). Fix: dark terminal surface at readable size or real captures. Command: polish.
- [P2] Download gives facts, not a path. Fix: one true next-step line; unsupported-Mac note. Command: clarify.
- [P3] Close undersells the finish. Fix: dark terminal surface for the close. Command: bolder.

## Persona Red Flags
Jordan: unglossed boxd/exe.dev/burn rate/Apple container; no install steps.
Riley: no gate for Intel/macOS 14.
Casey: no carry-forward for a Mac download; ~5,100px page; header targets 44px only under pointer: coarse.
Agent developer: "why not tmux/iTerm" unanswered; agents only in screenshots and deep list.

## Minor Observations
Header/hero download label mismatch; close "Read the docs" beside Download; "We believe…" in plain type; 10.2px mock text below the 11px floor.

## Questions to Consider
- What if the whole page were a terminal, sections as panes?
- One headline word a tmux user would believe?
- Why is the 10-second drag-to-split a screenshot rather than a demo?
