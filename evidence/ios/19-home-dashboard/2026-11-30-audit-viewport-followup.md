# T19 stable audit bounds · source and failed native follow-up

Current code source is `ee3a04e3388a82bb54198e25cb9416eed057db97`. It has source/pure-host evidence, **not native acceptance**. The experimental shared screen wrapper was separately restored at b5db to the exact earlier 3b bytes. Original and later failed receipts remain retained.

Actual 747 iPhone 17 Pro/iOS 27.2 simulator results are separate configurations:

| Configuration | Result | Meaning |
| --- | --- | --- |
| System Light |0 passed/2 failed/0 skipped |Demo stopped at an invalid ScrollView-origin invariant; unchanged System smoke failed anonymous Contrast.|
| System Dark |1 passed/1 failed/0 skipped |Same Demo invariant failed; unchanged System smoke passed.|
| Shared screen |2 passed/0 failed/0 skipped |SessionsDark audit and real synthetic Files import/save/rotate/Library acknowledgement.|
| Home regression |2 passed/0 failed/0 skipped |Full scrolling AX5 audit and complete fraction/dismissal; no timeout fallback.|

A ScrollView may legitimately begin at 0 while its content is inset. Its origin alone does not prove visible clipping. Neither Demo method reached its Sample audit. The meaningful [System Light anonymous Contrast screenshot](s03-2026-11-30-system-light-anonymous-red.png) has no visible Sample badge; the audit returned no element, so no label/cause is assigned. The original ee55 fully visible Sample finding and 3b cropped Sample finding stay distinct and open.

The source correction captures the initial first-row edge before the test scrolls. It uses the upper edge of the actual 40pt logo and 52pt profile control, less the component's existing 8pt padding; it validates real status/tab/child geometry. That stable explicit top is used with the actual ScrollView/app intersection and exact type/identifier/label/frame subtree membership. The unsound unconditional top exemption is removed. A fully visible Sample, fixed control, anonymous finding or non-rendering issue still fails. Existing bottom policy, audit masks/SDK remainder and default SystemSmoke file are unchanged. This observes a content boundary; it does not claim a direct UIKit adjustedContentInset measurement.

Reviewed #580 source 66bdd and its exact original call-count control are retained. A new outer-policy control actually failed 11 methods/2 assertions when an eager Bool defeated the inner optimization, then passed 11/0 after both layers and the callback became lazy. Visible, non-rendering and missing-viewport cases perform 0 membership lookups; only confirmed crop candidates query the exact subtree. No cached membership or broader waiver was added.

Earlier actual host checkpoints are preserved in [the receipt](2026-11-30-audit-viewport-followup.json): 8 methods/16 assertion failures; then 8/1 (CoreGraphics infinite sentinel); 8/0; centred-row 9/1→9/0; composition 11/2→11/0. These are pure enum controls using actual XCTest types with the published iOS-only bit names adapted for the macOS host. No app rendering, iOS typecheck or native audit is inferred.

Both hosted 747 attempts failed before acquiring a runner: zero job steps, no runner, GitHub's explicit capacity/acquisition annotation. Attempt 2 was the single authorized retry; no product change or additional retry follows from those outcomes. Historical 29bef remains a separate 9/9 hosted reference.

The owned simulator's original Light appearance was restored and it was shut down/preserved. The second setup used 12 GiB stable for 30s, 9.5 GiB prelaunch, 8 GiB in-run emergency and 8 GiB external guards. The earlier 9.5 GiB storage stop ran zero XCTest and remains a failed setup. Only synthetic/sample data was used; private paths, raw logs/xcresults and device identifiers are not published.

Open: fresh exact-source iOS build, actual System Light/Dark Sample and default smoke, shared-screen/AX5/fraction regressions, hosted gate and parent issue-level acceptance. #581 and #21 remain open. This is not a full broad T19, physical-device, iOS18, AudioGraph-by-ear, regular-width or production-readiness claim.
