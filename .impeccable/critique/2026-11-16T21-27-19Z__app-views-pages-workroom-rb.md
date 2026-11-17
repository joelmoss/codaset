---
target: app/views/pages/workroom.rb
total_score: 23
max_score: 32
na_heuristics: 7,10
p0_count: 0
p1_count: 2
target_identity: "file:/Users/joelmoss/dev/codaset/app/views/pages/workroom.rb"
target_fingerprint: "sha256:a0452ed22180d19519cbda018d694613308d5de96ebe83bdec356c6f946cdc7d"
target_path: /Users/joelmoss/dev/codaset/app/views/pages/workroom.rb
timestamp: 2026-11-16T21-27-19Z
slug: app-views-pages-workroom-rb
closed: true
---
Method: dual-agent (A: design-review subagent · B: detector/browser subagent)

## Design Health Score
| # | Heuristic | Score | Key Issue |
|---|---|---|---|
| 1 | Visibility of System Status | 3 | Version stated in three places; headline rotation uncued; no download size/format |
| 2 | Match System / Real World | 3 | "workroom" undefined until feature 05; ADE/TDE/EDE coined |
| 3 | User Control and Freedom | 2 | Autoplay loop video and endless headline rotation, no pause (WCAG 2.2.2) |
| 4 | Consistency and Standards | 3 | Header download wash vs solid yellow hero/close |
| 5 | Error Prevention | 3 | macOS 15+/Apple silicon in fine print under the button |
| 6 | Recognition Rather Than Recall | 3 | Linear; mobile header drops Changelog |
| 7 | Flexibility and Efficiency | n/a | Persuade surface, one path |
| 8 | Aesthetic and Minimalist Design | 3 | Calm; 12-item tail and text mocks add noise |
| 9 | Error Recovery | 2 | No unsupported-Mac or failed-download state |
| 10 | Help and Documentation | n/a | Persuade surface; Read the docs suffices |
| Total | | 23/32 | Good (72%) |

## Design Specificity Verdict
Partly grounded, mostly generic (~35%). Owned: IDE/ADE/TDE/EDE headline, real video, real crops, disciplined yellow. Generic: stock dev-tool landing skeleton; the side-by-side workrooms idea never shapes the layout; signature split feature shown as an 862x61 tab strip.
Detector (URL scan; .rb not scannable): 9 hits / 2 rules. undersized-ui-text x3 on footer wordmark at 9.5px (confirmed; missed by review). numbered-section-labels x6 on "01 / 18".."06 / 18" (advisory; present, labels 12px). No measurement false positives. Overlay unavailable: page CSP blocked injected script.

## Priority Issues
- [P1] Template composition undersells product character; split feature is a sliver. Fix: real UI carries structure (sticky shot or dark split-pane band), real 2-pane capture, real crops for mocks. Command: layout, then bolder.
- [P1] Download moment hides compatibility, no reassurance. Fix: macOS 15+/Apple silicon at full size in the button group; format/size if the feed has it; "All releases" link; no unreal claims. Command: clarify.
- [P2] Motion without control competing in the first viewport. Fix: rotate once and settle on a defining phrase; pause/play on the video. Command: animate.
- [P2] Middle sags; "workroom" defined too late. Fix: one-line definition under hero; philosophy to a pull-quote; cluster the 12 extras; drop "01 / 18". Command: distill.
- [P3] Footer wordmark 9.5px; hero video illegible at 375px. Fix: absolute 11px wordmark; narrow-screen crop. Command: adapt.

## Persona Red Flags
Jordan: undefined workroom/ADE/TDE/EDE/pane; headline moves; Mac eligibility in fine print.
Riley: no unsupported-OS/failed-download state; nowrap mocks barely fit at 375px; light poster on dark page.
Casey: illegible video; header loses Changelog; ~5,100px scroll; header targets 29-32px unless pointer: coarse.
Multi-project agent developer: "replace my terminal or sit beside it?" unanswered; agents/shells unnamed; containers/SSH absent from the hero; no community-signal slot.

## Minor Observations
Two-brand story only in the footer; "12 more" duplicates "/ 18"; confirm "58 families, ~120 variants"; closing card has no secondary link. Review's --text-2 contrast concern does not hold (~6.6:1 light, 8.3:1 dark).

## Questions to Consider
- Why does the first screen look like a document, not a workroom?
- Is "your IDE, ADE, TDE, EDE" a promise or an evasion?
- Which of the 18 features would you cut if the video carried the decision?
