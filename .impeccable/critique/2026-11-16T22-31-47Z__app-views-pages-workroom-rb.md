---
target: app/views/pages/workroom.rb
total_score: 23
max_score: 32
na_heuristics: 7,10
p0_count: 0
p1_count: 2
target_identity: "file:/Users/joelmoss/dev/codaset/app/views/pages/workroom.rb"
target_fingerprint: "sha256:7cd6e27c7b91925546c4851bfb6dac51111586daca160b70d942fdc70d279748"
target_path: /Users/joelmoss/dev/codaset/app/views/pages/workroom.rb
timestamp: 2026-11-16T22-31-47Z
slug: app-views-pages-workroom-rb
---
Method: dual-agent (A: design-review subagent · B: detector/browser subagent)

## Design Health Score
| # | Heuristic | Score | Key Issue |
|---|---|---|---|
| 1 | Visibility of System Status | 3 | Version, size, pause state honest; headline settles quietly |
| 2 | Match System / Real World | 3 | Plain copy fits; "helper" on the map not tied to the lead |
| 3 | User Control and Freedom | 3 | Video pausable; headline self-stops under 5s |
| 4 | Consistency and Standards | 3 | "Download v3.0.0" vs "Download for Mac" |
| 5 | Error Prevention | 3 | Requirements at full size; CLI for other computers |
| 6 | Recognition Rather Than Recall | 3 | "workroom" defined only after the video |
| 7 | Flexibility and Efficiency | n/a | Persuade surface |
| 8 | Aesthetic and Minimalist Design | 3 | Disciplined; long scroll |
| 9 | Error Recovery | 2 | Mobile mock lines silently ellipsised, including the fix |
| 10 | Help and Documentation | n/a | Persuade surface |
| Total | | 23/32 | Good (72%) |

## Design Specificity Verdict
Mostly specific for the first time: lit rooms, helper map, yellow as "running", one terminal surface. Generic seam: the skeleton and the 12-item tail. Detector 0; contrast 6.6:1 / 7.1:1 / 6.6:1; no overflow at 375/320; no console errors; smallest text 11.06px. Overlay unavailable (CSP).

## Priority Issues
- [P1] Headline settled state is a fragment ("your EDE"); static/reduced-motion state is "It's your IDE". Fix: settle on "It's your EDE" and make it the static state. Command: clarify.
- [P1] Mobile mock lines truncated at 375px (confirmed: "Gemfile.lock moved but the gem was never", "→ bundle install [ Insert ] [ Investigate ]"). Fix: wrap below 48rem. Command: adapt.
- [P2] Dense hero; expansion line 13.2px on mobile (confirmed). Fix: floor the expansion size; merge hero note lines. Command: distill.
- [P2] 12-item tail between the band and the close. Fix: trim or move after the close. Command: distill.
- [P3] No slot for real proof. Command: onboard.

## Persona Red Flags
Jordan: headline doesn't say what it is; helper/host undefined. Riley: reduced motion shows only "It's your IDE"; clipped mocks; fallback can be stale. Casey: tiny video; 13px expansion; rooms off below 48rem. Agent developer: no pointer to the docs page for the helper.

## Minor Observations
Header wash pill near-invisible on light; "Older versions" and "open source" read as one link; two hero elements carry an unexplained "SOURCE." animation name.

## Questions to Consider
- Which on-screen word says "Mac app for agents and terminals" in 5 seconds?
- Why does the helper map come after a statement and a video that say less?
- What if the video were the hero and the lead sentence the headline?
