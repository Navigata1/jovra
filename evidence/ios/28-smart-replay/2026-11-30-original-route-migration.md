# Original Replay route regression migration

The merged screen says **Match replay**. Its frame control is the `playback.readout` button's spoken value (`f N · …`), and stepping uses `transport.nextFrame`. Five original navigation/Library/recovery callsites still expected the old screen title or controls. This follow-up changes tests and their shared frame-state assertion only.

## Executed evidence

At exact `32248e07e2c0e2c42bfbb6f5bad74278a9984d73`, the five ordinary original methods passed on each assigned simulator: **iPad 5/0/0 and iPhone 5/0/0**. These include the original real recording/relaunch/Library audits at normal size and AX5, the fixture-recording walking skeleton, empty-library deep link, and landscape paused frame **0 → 1**. No audit helper, filter, persistence assertion or original timeout was relaxed. Raw XCResult case/summary/log hashes and preserved priority-inversion runtime warnings are in the companion receipt. The iPad was returned Shutdown; the iPhone Booted and actually portrait; both were freshly verified unpaired.

The historical wording-branch walking-skeleton failures remain distinct: `f2900dfe` failed on iPad at 34.934 seconds and iPhone at 36.794 seconds at the obsolete heading, after its wording assertions. Replay product sources were identical to this lane's original base; resources/test wording differed. The other stale callers were source-identified, not represented as separately executed baseline REDs.

The first iPad seed test passed, then its supervisor failed an incorrect expectation that the initially-Shutdown simulator would remain Booted. Xcode had correctly restored Shutdown. The original failed supervisor/receipt was retained; only the subsequent phase-boundary admission was corrected, with no test retry. Helper import/setup-only outcomes are separate from the seven actual unchanged helper host controls.

## Recovery and publication scope

The opt-in recovery completed **three phases, 3/0/0**, on the same frozen `32248e07` test source with a generated isolated app identifier and a fresh owned simulator: record two parts and terminate before Save; cold-launch partial adoption; cold-launch again with no repeated announcement. Both recovery opens required actual frame **0 → 1**. The existing descriptor/MCM-checked helper verified the pending fixture before synthetic damage, then verified unchanged kept media/journal and byte-identical adoption/reopen snapshots. Fresh ownership/runtime/no-pair checks separately preceded shutdown and deletion; the exact owned simulator was removed. No other device was changed by the recovery harness.

The first attempt remains **operator-failed** despite its real recording test passing 1/0/0: Python plistlib rejected simctl’s actual OpenStep inventory format before any pending/damage helper call. Its owned simulator was verified and removed. The authorized replacement used the same immutable artifacts in a distinct fresh UUID/container, after a bounded Apple plutil correction passed five captured-format positive/negative controls. The original attempt is not folded into the corrected three-phase result. Exclusive stopped-app observations are not a hostile-process lock; there is no new general-purpose custody claim.

The publication source was reconciled without conflict against main `18a63266068a7ef090e6f3183a2d3cc7bb1cf08c`. All five changed UI/support files remain byte-identical to tested `32248e07`; the entire app product tree is exact current main. This is source rebind evidence, not a runtime transfer to the new head. Fresh hosted CI remains required.

Frame-state advancement is not independent decoded-pixel evidence. No physical-device, whole-suite, full T28 or original-failure causation claim. The explicitly fresh no-context Library test proves the real missing-session error and cover dismissal, rather than changing the product route.

## Separate remaining migration

`ProcessingQueueUITests` and `VisionPipelineUITests` still reference `replay.frame`/`replay.frame.next` (and old separate Play/Pause controls). They need a separate source-bound migration to `playback.readout`, `transport.nextFrame` and the labeled `transport.playPause` toggle. Keep actual frame advancement distinct from decoded-pixel proof; this receipt does not claim those callers pass.
