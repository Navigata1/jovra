# T19 source-bound native follow-up · 2026-11-30

Home/Fraction product source at `3fc8d7cb9a5eeb70ef065a0ed52faa298d762297` passed three focused native methods on an authentic portrait iPhone 17 Pro simulator (1206×2622, iOS 27.2/build 24B8117): the full scrolling AX5 demo audit, original fraction-value assertions, and new whole-card containment. The audit mask, issue handler and exclusions are unchanged; no timeout fallback appears in this run. This does not reclassify earlier full-run failures or prove a cause for XCTest's audit timeout.

Fresh main `f985835692fd6d9e5bb6f52ea6b37a3c1d61fa4d` was then integrated into `7c660b995a3aef3308eb30daadecf9f6fb8ff7e5`. Home and Fraction product bytes stayed identical. Four test-only lines extend the containment control with a native slow swipe, fraction disappearance and selected Home tab. That one method passed separately in 26.920s. These are separate 3/0 and 1/0 receipts, not a fabricated combined 4-test run.

| Source | Actual result | What it establishes |
| --- | --- | --- |
| `a8d4499b` |40 passed/2 failed/0 skipped |Broad run failed the AX5 audit and fraction tap (which selected Profile).|
| `695d17ad` |1 passed/1 failed/0 skipped |The strict clear-viewport check refused review-step placement before any AX5 audit result.|
| `faf1715a` |2 passed/0 failed/0 skipped |Bounded held-endpoint panning reached all four targets; AX5 audit and fraction AX-value test passed. Pixel inspection still found fraction clipping.|
| `3e6de637` |1 passed/0 failed/0 skipped |An insufficient inner-AX geometry check passed while its screenshot reproduced clipping. It is not accepted visual proof.|
| `694caeb8` |0 passed/1 failed/0 skipped |Genuine whole-card containment RED: card bottom902 exceeded app bottom874; title and top of67% were clipped.|
| `3fc8d7cb` |3 passed/0 failed/0 skipped |Compact sheet keeps the complete title/value/fraction/definition/Sample badge visible; original AX5 audit and value assertions also pass.|
| `7c660b99` |1 passed/0 failed/0 skipped |Same card containment plus native dismissal back to selected Home on the fresh-main composition.|

At 3fc, the actual clear Home viewport was `(0,62,402,689.3333)` points. All four target frames fit within it. The fully visible chart has readable Wk1/Wk4 labels, and the complete review-step card fits above the actual tab bar. The 10 pt pan lane relies on this source's 20 pt card inset; the native result establishes reachability for the observed layout, not every future screen width.

- [AX5 chart, source 3fc](s03-2026-11-30-ax5-trend.png)
- [AX5 review step, source 3fc](s03-2026-11-30-ax5-steps.png)
- [Original clipped fraction RED, source 694](s03-2026-11-30-fraction-clipped-red.png)
- [Complete fraction sheet GREEN, source 3fc](s03-2026-11-30-fraction-sheet.png)
- [Home after native dismissal, source 7c](s03-2026-11-30-fraction-dismissed.png)

The compact placement repair changes only `FractionPopoverModifier`: the existing sheet adaptation applies at normal as well as accessibility text sizes; regular-width screens retain platform popovers. All content, ratio arithmetic, provenance, Sample handling, state bindings and existing AX-size scrolling stay unchanged. The rendered clipping finding is closed for the observed normal-size phone state. Regular-width and other fraction sizes are not newly proven by this control.

The 5-case blank-profile host control remains bound to 40d (the preceding policy failed 2 cases). The broader a8 native run contains the actual Welcome/ExploreDemo, blank-profile real-plus-sample, empty, route and unit behavior results; its 40/2 result stays failed. Current localization tools passed 32+19 tests; literal/copy lint and the one owned Home catalog have 0 findings/problems.

The initial 98 run interrupted by storage, all later failures, old screenshots and raw private xcresults remain retained. The historical trend JPEG still duplicates the steps JPEG (SHA256 `26111d6f2324c288265524566eaaf1718f941dca456cecfe8d8c976ed1928a8d`); it is not chart evidence and was not replaced. See the initial [reconciliation](2026-11-30-reconciliation.md) and exact source/image/raw-receipt hashes in [the sanitized receipt](2026-11-30-native-followup.json).

Only bundled synthetic Sample data is shown. Raw logs/xcresults stay private because they contain machine-local paths. Existing owned simulator identity/no-pair checks preceded each shutdown and the device was preserved. Internal 9.5 GiB/build-volume 8 GiB guards remained active; measured minima are in the receipt. An early attempt to launch the dismissal wrapper before its preparation file existed ran no Xcode/test and is retained privately as a setup error; the actual method was invoked once.

Open gates: the full broad current-composition suite has not been rerun; iOS18 runtime, physical-device layout, VoiceOver Audio Graph playback by ear and fresh regular-width fraction behavior remain unverified. This evidence does not close the whole ticket, unrelated deferred interactions or any measured-tennis/production-readiness gate.

The actual selectors are:

- `JovraUITests/HomeDashboardUITests/testDemoAtAX5PassesTheAudit`
- `JovraUITests/HomeDashboardUITests/testFirstServesFractionIsOneTapAway`
- `JovraUITests/HomeDashboardUITests/testFractionPopoverKeepsItsCompleteValueAndDefinitionVisible`

Reproduce the focused scope using `scripts/ios/generate.sh`, source-bound arm64 `build-for-testing`, and `test-without-building` with one unique result path, `-parallel-testing-enabled NO -jobs 2`, and the three named `HomeDashboardUITests` methods above. Select only the containment method for the separately recorded dismissal control at 7c. Use only an owned simulator, verified synthetic fixture cache and the documented disk guards; never overwrite a prior result bundle.
