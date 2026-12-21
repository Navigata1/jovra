# Performance smoke (T62)

Fixed thresholds, one source of truth: [`performance-thresholds.json`](performance-thresholds.json). JovraTests reads
it through `PerformanceBudget`, and `scripts/ios/perf-check.py` reads it to gate the XCTest metrics. Change a
threshold only with lead approval; `PerformanceBudgetTests` is the tripwire that names every value.

| Metric | Threshold | Measured by |
|---|---|---|
| `coldLaunch` | at most 1.5 s | `PerformanceSmokeUITests.testColdLaunch`: `XCTApplicationLaunchMetric`, 5 measured launches, mean |
| `refold` | at most 50 ms | `RefoldPerformanceTests`: fold + stats + replay point index over the 124-point sample, 10 measured runs, mean (warm-up dropped) |
| `replaySeekP95` | at most 200 ms | `ReplaySeekPerformanceTests`: 100 seeded exact seeks on the sample match video, each timed until the decoded frame at the target time is available, nearest-rank p95 |
| `libraryScrollHitchRatio` | at most 5 ms/s | `PerformanceSmokeUITests.testScrollingTheLibraryOf200Sessions`: flicks through the `-library library200` fixture, the scroll-deceleration signpost metric's hitch time ratio, mean |
| `recordingPeakMemory` | at most 300 MB | `RecordingMemoryPerformanceTests`: a 30-minute fixture-camera recording through `NativeCaptureCoordinator`, `phys_footprint` every 5 s, peak |
| `recordingMemoryGrowth` | under 20 MB | the same run: median footprint in the minute ending at 30:00 minus the median in the minute starting at 5:00 |

The hosted tests (`refold`, `replaySeekP95`, both recording metrics) assert their threshold themselves, so they fail
wherever they run, including the regular `JovraTests` run in CI. The recording test skips unless
`JOVRA_PERF_RECORDING_MINUTES` is set (the runner sets it through `TEST_RUNNER_JOVRA_PERF_RECORDING_MINUTES`).
The UI metrics have no in-test assertion (XCTest gives a test no access to its measured values), so
`perf-check.py` gates them from the result bundle.

## Running it

```sh
SIMULATOR_ID=<your simulator> DERIVED_DATA=$PWD/.derivedData scripts/ios/perf-smoke.sh          # PR-sized: everything but the 30-minute recording
SIMULATOR_ID=<your simulator> DERIVED_DATA=$PWD/.derivedData scripts/ios/perf-smoke.sh --long   # nightly: adds the 30-minute recording
SIMULATOR_ID=<your simulator> DERIVED_DATA=$PWD/.derivedData scripts/ios/perf-negative-fold.sh  # seeded negative control
```

`perf-smoke.sh` builds Release with testability on and code coverage off (coverage instrumentation inflates the
numbers), runs the classes above, prints the per-class counts and one `PERF` line per metric, and exits non-zero
on any breach or any required metric without a value. The nightly workflow
[`ios-nightly.yml`](../../../.github/workflows/ios-nightly.yml) runs `--long` on demand only (`workflow_dispatch`, no
schedule).

## Simulator baselines

Recorded 2026-12-20 on an **iPhone 17 Pro simulator, iOS 27.2 (24B8117), Xcode 27.2 (27B52)**, on an Apple silicon
Mac. Simulator numbers are not device numbers; device measurements are pending (the lead runs hardware gates).

| Metric | Baseline | Verdict | Notes |
|---|---|---|---|
| `coldLaunch` | 2.19 s (2.14, 2.13, 2.38, 2.13, 2.19) | FAIL on the simulator | Release, coverage off. A blank SwiftUI app measured 1.94 s on the same simulator with the same metric, so the simulator's launch floor alone is above 1.5 s. Other runs: 2.30 s (Release), 2.22 s (Debug). Device-pending. |
| `refold` | 0.74 ms (max 0.82 ms) | PASS | Debug: 3.27 ms. |
| `replaySeekP95` | 22.3 ms (p50 13.3 ms, max 24.0 ms) | PASS | Every one of the 100 seeks reached its exact frame. Debug: 23.1 ms. |
| `libraryScrollHitchRatio` | not recorded | DEVICE-PENDING | XCTest records hitch metrics only on a device. On the simulator the run records the deceleration duration, 1.95 s per iteration, and the test takes about 10 minutes (each synthesized flick re-snapshots the 200-card list). |
| `recordingPeakMemory` | 262.2 MB | PASS | 30:02.7 recorded with the fixture camera at the default 1280x720 preset. Steady state 253 to 255 MB with brief spikes to 262 MB. |
| `recordingMemoryGrowth` | 0.50 MB | PASS | Median 254.0 MB in minute 5 to 6, 254.5 MB in minute 29 to 30. |

These are the numbers of one `scripts/ios/perf-smoke.sh --long` run (12 tests passed; the gate exits 1 on
`coldLaunch`). Evidence: `evidence/ios/t62-performance-smoke/`.

The seeded negative control (a 200 ms sleep at the top of `ScoringEngine.fold`) measured 205 ms and failed the refold
threshold; see `evidence/ios/t62-performance-smoke/`.

## Device-pending

- device-pending: cold launch on an iPhone (the threshold is a device budget; the simulator floor exceeds it).
- device-pending: the library scroll hitch ratio (XCTest records it on a device only).
- device-pending: the 30-minute recording's peak memory and growth with the real camera (this suite uses the fixture camera).
- device-pending: replay seek p95 and refold on a device.
