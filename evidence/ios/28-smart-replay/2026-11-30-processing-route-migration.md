# Processing and Vision Replay controls

The three original journeys opened **Match replay** but still waited for the removed `replay.play` / `replay.frame` controls. The unchanged baseline executed once at compiled source `32248e07`: **0 passed, 3 failed, 0 skipped**. All three failed at those obsolete queries after their earlier recording/analysis checks. The exported failure AX trees contain the actual paused Play toggle, Next frame and `playback.readout` value `f 0`; there is no `replay.error`. The two affected source files are byte-identical in baseline preparation head `447d7a0f`; executable app proof remains historical `0e` product, not a transfer to current main.

Exact test-only source `8496ec87` uses the current readout value and `transport` controls. Original progress, pause/resume, analysis Retry, checkpoint, output and resume-log assertions remain. Both Processing opens now require paused frame **0 → 1** and no error. The Vision case retains frame **0 → 1** and its actual Play → Pause → Play toggle labels. The original 15/20/10-second waits are retained; existing bounded control positioning is reused. No product, analyzer, fixture or shared-helper code changed.

## Native result

The same three original journeys passed **3/0/0**, with no expected failures, on the assigned iPad Pro 11-inch (M5), iOS 27.2 build 24B8117, arm64: failure/Retry path **79.241s**, paused/resumed progress **54.853s**, real fixture Vision recording/replay/checkpoint path **192.961s**. Source, selected cases/destination, frozen app/runner/unit trees and strict signatures were checked. The assigned iPad was returned Shutdown/unpaired and released. Raw summary/tests/log/source/image/ownership SHA256 values and runtime warnings are in the JSON.

An earlier cold build was interrupted (exit 75, before tests) to move from a nearly full older image to the existing approved Composed-Sim volume. That interruption and all three original assertion failures remain preserved. The successful build used the exact same source on the larger volume with unchanged disk floors and one Xcode job.

The full-display image was captured after the paused single-frame step and shows the actual Replay controls, `f 1` readout and synthetic Sample footage. Automatic baseline app recordings showed the underlying Processing cover; those are not claimed as foreground Replay pixels. No independent decoded-frame pixel oracle is asserted by this change.

## Limits

This is three selected UI journeys, not the full Processing/Vision classes or full T27/T28. The selected Vision case verifies real checkpoint movement, both output files completing and the resume log. Its separate uninterrupted byte-reference comparison method remains source-unchanged but was not selected for these runs. Fixture progress and `visionFixture` remain opt-in test inputs; production analyzer/provider/owner gates are unchanged. No physical-device, production-ML, full accessibility-audit or full-ticket completion claim. Fresh exact-head hosted checks, including the older compiler, remain required.
