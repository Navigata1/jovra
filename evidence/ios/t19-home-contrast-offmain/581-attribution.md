# #581: stored-session Home, system Light, anonymous contrast

Simulator: iPhone 17 Pro, iOS 27.2 (a simulator owned by this ticket). All data synthetic: the bundled Sample
library, Home's DEBUG scenarios, and synthetic fixture clips imported by `ImportSourcesUITests`.

## What #581 reported

Default Home with stored sessions, actual system Light: the audit moved the page by 59.67 pt, the helper repeated it at
the settled position, and the repeat reported `Contrast failed for SwiftUI.AccessibilityNode` with no element. The
Demo with Sample labels passed, and so did Dark.

## Outcome: does not reproduce on current main; no audit exception added

This branch adds **no** audit exception. Home's audits and the system-appearance smoke test call the plain
`auditScreen` with every audit type, and none of them opts in to `allowUnplacedContrastUnderTabBar`. An element-less
contrast finding on Home, or on the smoke test's landing screen, therefore fails the run.

An earlier revision of this branch opted Home and the smoke test in to that exception. Review showed the green result
never depended on it: in the run at `e043f9b5` the helper's "contrast issue with no element ignored" line appeared
0 times and `SwiftUI.AccessibilityNode` appeared 0 times. Because the exception was never used, it was removed.

## Runs with the full audit and no exception (current branch)

| Run | Simulator appearance | Result |
| --- | --- | --- |
| `HomeDashboardUITests`, `JovraSmokeUITests`, `AuditExceptionTests`, `ScrollViewportAuditTests` | Light | 51 passed / 0 failed / 0 skipped |
| The five system-appearance tests (4 Home, 1 smoke) | Dark | 5 passed / 0 failed / 0 skipped |
| `testStoredSessionsInSystemAppearancePassTheAudit` and `testSystemAppearanceIsFollowed`, `-test-iterations 10` | Light | 10 of 10 passed for each |

In all three result bundles' action logs, the helper's "contrast issue with no element ignored" line appears 0 times,
"no element: FAILS" appears 0 times and `SwiftUI.AccessibilityNode` appears 0 times. In the Light suite run, the smoke
test logged the same 59.67 pt audit-driven move #581 describes. Only placed findings were set aside while the page
moved, and the repeat at the settled position passed.

The new `HomeDashboardUITests/testStoredSessionsInSystemAppearancePassTheAudit` reproduces #581's condition: stored
sessions of the player's own, no Sample badges, the actual simulator appearance, a slow swipe before the audit. It
stays in the suite as a regression guard.

## Earlier reproduction attempts (same app code)

| Run | State | Result |
| --- | --- | --- |
| `JovraSmokeUITests/testSystemAppearanceIsFollowed`, 7 runs | the simulator's own library seeded with 3 to 4 synthetic imports (2 to 3 sessions in the window, 0m, no match, as in #581's screenshot) | 7 passed |

Every one of the 7 smoke runs logged the same audit-driven move #581 describes ("the audit moved the page by
59.666666666666686 pt"). The findings set aside during that move were placed findings on high-contrast text (the
chartreuse "Record a session" button, the tile captions), which shows the renderer sampling moving pixels. The repeat
at the settled position passed in all 7 runs.

## Attribution sweep (diagnostic, not committed)

A local diagnostic launched Home in system Light, moved the page 7 pt at a time with a held drag (no fling), waited
for it to settle, ran `performAccessibilityAudit(for: .contrast)` with a handler that records and accepts every
finding, and snapshotted the scroll subtree for text under the status bar or within 16 pt of the tab bar. It is not
committed because it cannot fail.

| State | Settled positions | Anonymous findings |
| --- | ---: | ---: |
| Simulator library: 3 synthetic imports (no match, back-up row) | 55 | 0 |
| `practiceOnly` scenario | whole page | 0 |
| `realPlusSample` scenario | whole page | 0 |

Across all three states the audit returned 231 placed contrast findings. 100 were the lone dash ("—", the helper's
existing glyph exception). The other 131 were all on text whose frame reached within 16 pt of the tab bar or lay
beneath it. Those are placed findings, which the helper's existing clipped-content rule already handles. **None was
on fully visible text, and none was anonymous.**

## What is and is not shown

- Shown: the #581 condition passes the full audit, with no exception, in every run listed above.
- Shown: the colour roles pass wherever the text is clear of both bars. No colour change was made.
- Not shown: the anonymous node itself was never captured, so #581's original finding has no attribution. If it
  appears again, the full audit now fails the run, and that failure is the reproduction to attach to a reopened #581.
