# #581: stored-session Home, system Light, anonymous contrast

Simulator: iPhone 17 Pro, iOS 27.2 (a simulator owned by this ticket). All data synthetic: the bundled Sample
library, Home's DEBUG scenarios, and synthetic fixture clips imported by `ImportSourcesUITests`.

## What #581 reported

Default Home with stored sessions, actual system Light: the audit moved the page by 59.67 pt, the helper repeated it at
the settled position, and the repeat reported `Contrast failed for SwiftUI.AccessibilityNode` with no element. The
Demo with Sample labels passed, and so did Dark.

## Reproduction attempts (this branch, unchanged app)

| Run | State | Result |
| --- | --- | --- |
| `JovraSmokeUITests/testSystemAppearanceIsFollowed`, 7 runs | the simulator's own library seeded with 3 to 4 synthetic imports (2 to 3 sessions in the window, 0m, no match, as in #581's screenshot) | 7 passed |
| `HomeDashboardUITests` system tests (stored sessions, practice only, demo) | DEBUG scenarios | passed |

Every one of the 7 smoke runs logged the same audit-driven move #581 describes ("the audit moved the page by
59.666666666666686 pt"). The findings set aside during that move were placed findings on high-contrast text (the
chartreuse "Record a session" button, the tile captions), which shows the renderer sampling moving pixels. The repeat
at the settled position passed in all 7 runs. The anonymous finding did not reproduce.

## Attribution sweep

A local diagnostic (not committed: it can't fail) launched Home in system Light, moved the page 7 pt at a time with a
held drag (no fling), waited for it to settle, ran `performAccessibilityAudit(for: .contrast)` with a handler that
records and accepts every finding, and snapshotted the scroll subtree for text under the status bar or within 16 pt
of the tab bar.

| State | Settled positions | Anonymous findings |
| --- | ---: | ---: |
| Simulator library: 3 synthetic imports (no match, back-up row) | 55 | 0 |
| `practiceOnly` scenario | whole page | 0 |
| `realPlusSample` scenario | whole page | 0 |

Across all three states the audit returned 231 placed contrast findings. 100 were the lone dash ("—", the helper's
existing glyph exception). The other 131 were all on text whose frame reached within 16 pt of the tab bar or lay
beneath it (the latest session title and caption, the back-up row, the trend card's message, the window caption).
**None was on fully visible text.**

## Conclusion and change

- The colour roles are not the cause. `textSecondary` (#4D5853 on ivory) and the other text roles pass in every
  settled position where the text is clear of both bars.
- The failing finding fits the helper's documented artefact. The audit names a SwiftUI child node it cannot hand
  back as an element while scroll-content text sits under the tab bar, and here that happened after the audit itself
  scrolled card text under the bar. Home's audits (`HomeDashboardUITests.auditHome`) and the system-appearance smoke
  test, which lands on Home, now opt in to `allowUnplacedContrastUnderTabBar`. Nothing else changes: placed findings,
  every other audit type, and an element-less finding with nothing under the bar still fail. Each use is logged with
  the text under the bar. `AuditExceptionTests` keeps the negative controls.
- Not proved: the anonymous finding itself was not reproduced on this branch, so its node is attributed by the
  conditions it occurred under (audit-driven movement, text under the bar) and by the sweep, not by a captured element.
