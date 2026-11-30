# Original Replay route regression migration

The merged screen says **Match replay**. Its frame control is the `playback.readout` button's spoken value (`f N · …`), and stepping uses `transport.nextFrame`. Five original navigation/Library/recovery callsites still expected the old screen title or controls. This follow-up changes tests and their shared frame-state assertion only.

## Executed evidence

At exact `32248e07e2c0e2c42bfbb6f5bad74278a9984d73`, the five ordinary original methods passed on each assigned simulator: **iPad 5/0/0 and iPhone 5/0/0**. These include the original real recording/relaunch/Library audits at normal size and AX5, the fixture-recording walking skeleton, empty-library deep link, and landscape paused frame **0 → 1**. No audit helper, filter, persistence assertion or original timeout was relaxed. Raw XCResult case/summary/log hashes and preserved priority-inversion runtime warnings are in the companion receipt. The iPad was returned Shutdown; the iPhone Booted and actually portrait; both were freshly verified unpaired.

The historical wording-branch walking-skeleton failures remain distinct: `f2900dfe` failed on iPad at 34.934 seconds and iPhone at 36.794 seconds at the obsolete heading, after its wording assertions. Replay product sources were identical to this lane's original base; resources/test wording differed. The other stale callers were source-identified, not represented as separately executed baseline REDs.

The first iPad seed test passed, then its supervisor failed an incorrect expectation that the initially-Shutdown simulator would remain Booted. Xcode had correctly restored Shutdown. The original failed supervisor/receipt was retained; only the subsequent phase-boundary admission was corrected, with no test retry. Helper import/setup-only outcomes are separate from the seven actual unchanged helper host controls.

## Recovery and publication scope

The opt-in three-phase partial recovery is **prepared and independently source-reviewed, but native execution is queued** behind reserved workers. Its generated app identifier and fresh token-named simulator isolate synthetic FixtureCamera media. It requires a real one-test PASS and independently observed stopped app before the existing descriptor/MCM-checked helper can damage its own first segment. No recovery runtime or byte-identical reopen result is claimed yet.

The publication source was reconciled without conflict against main `18a63266068a7ef090e6f3183a2d3cc7bb1cf08c`. All five changed UI/support files remain byte-identical to tested `32248e07`; the entire app product tree is exact current main. This is source rebind evidence, not a runtime transfer to the new head. Fresh hosted CI remains required.

Frame-state advancement is not independent decoded-pixel evidence. No physical-device, whole-suite, full T28 or original-failure causation claim. The explicitly fresh no-context Library test proves the real missing-session error and cover dismissal, rather than changing the product route.

## Separate remaining migration

`ProcessingQueueUITests` and `VisionPipelineUITests` still reference `replay.frame`/`replay.frame.next` (and old separate Play/Pause controls). They need a separate source-bound migration to `playback.readout`, `transport.nextFrame` and the labeled `transport.playPause` toggle. Keep actual frame advancement distinct from decoded-pixel proof; this receipt does not claim those callers pass.
