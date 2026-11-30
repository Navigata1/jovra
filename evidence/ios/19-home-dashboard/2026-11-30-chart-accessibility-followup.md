# Chart accessibility correction and original audit follow-up

The independently useful chart correction is source-bound to `c227409b0f007c5b2b48213c3db400a181b6d3e6`. The real rendered Sample trend had four accessible values of **144, 165, 189 and 201**, although its actual percentages are **48%, 55%, 63% and 67%**. The same literal native control first failed at `e21f1c33` with “total144” versus “48%”. The correction hides only decorative Area/Point contributions and gives the existing Line contribution the localized week and actual percentage. Data, visible marks, axes and the custom AudioGraph descriptor are unchanged.

The unchanged existing chart label/headline test and the real four-point regression both passed on an iPhone 17 Pro / iOS 27.2 build 24B8117 arm64 Simulator. The four point frames match the baseline. This proves accessible values for that synthetic route; it does not prove physical VoiceOver speech or AudioGraph sound by ear.

## Separate original native configurations

| Configuration at c227 | Passed | Failed | Skipped | Expected failures |
| --- | ---: | ---: | ---: | ---: |
| Chart label/headline + literal percentage control | 2 | 0 | 0 | 0 |
| Original System Light demo + default smoke | 0 | 2 | 0 | 0 |
| Same original methods in System Dark | 2 | 0 | 0 | 0 |
| Original AX5 Home `.all` audit | 1 | 0 | 0 | 0 |

The Light failures are still **anonymous Contrast**. The default smoke fails its first visible audit before any swipe. Its failure screenshot shows the hero and session summary, with no visible Sample badge; neither that screenshot nor the anonymous node assigns a cause. The demo failure is separately retained. The chart correction does not clear either original Light method, #581 or #21.

The AX5 method passed in 153.511 seconds with the existing two settled-position repeats. There was no Code−56 timeout or type-split fallback in this configuration. The unchanged `.all` mask, handler and full containment assertions remain. The attached AX5 image shows the full plot and first/last week labels; the section heading above is partially outside the scrolled viewport, so this is not a whole-page screenshot claim. The earlier c6 timeout and all earlier failures remain historical failures, not overwritten by this run.

## Source, build and custody

The first fresh-worktree build stopped with exit 65 before any test: its ignored synthetic sample cache was absent. Eleven exact previously verified sample files (43,169,127 bytes) were copied without rerendering, skipping or source changes; the incremental build succeeded. All 206 signed product file hashes remained unchanged after the tests and app/runner strict deep signatures passed. Twelve base synthetic MP4s match the previous verified bundle; four inherited caption test resources fully decoded. Private contrast-probe code and opt-in markers are absent from the public binary.

Every selected case ran once. No resource guard stopped a run. Sampled minima were 11.915 GiB internal, 21.511 GiB results and 9.664 GiB products; the backing drives also remained above their floor. Appearance was restored to Light, then the same owned existing simulator was freshly verified Shutdown and unpaired, without deletion. Temporary monitor sampling-error repair and its owned-subprocess RED/GREEN are operator tooling evidence, not product tests.

The clean merge `5fe04e470e5178b4d0701e586fb2f6b0b7d83eb3` combines c227 with main `18a63266`. Exercised Home, shared design system, Welcome, launch, Home tests and audit-policy files remain byte-identical. This is a **source-only rebind**: native results remain c227 results. The historical `f5f4f66d` hosted 9/9 success and Xcode 16.4 app/package counts remain tied to that earlier head; UI tests compiled there but did not execute. Fresh hosted checks for this publication remain required.

The private e21 first-pass attribution probe retained the same anonymous failure with byte-identical endpoint PNGs and normalized AX. Endpoints do not establish continuous rendering or a cause. That opt-in diagnostic stays off the release branch. A subsequent discriminating experiment is separate work, not a reason to weaken the release audit.

## Durable evidence and limits

The [machine-readable receipt](2026-11-30-chart-accessibility-followup.json) records exact case IDs, source and raw summary/tests/log hashes, image hashes and qualifications. Only synthetic/Sample screenshots are published:

- [Correct four-point chart](s10-2026-11-30-chart-accessible-percentages.png)
- [AX5 plot and end labels](s11-2026-11-30-ax5-trend-audit-pass.png)
- [Original System Light demo failure](s12-2026-11-30-light-demo-contrast-still-red.png)
- [Original System Light default failure](s13-2026-11-30-light-default-contrast-still-red.png)

See the [earlier c6 matrix](2026-11-30-c6-native-matrix.md) and [viewport chronology](2026-11-30-audit-viewport-followup.md) for preserved REDs, invalid frame-origin assertions, original visible/cropped Sample findings, timeout, fraction containment/dismissal and host controls. They retain their own source pins. The historical duplicate trend JPEG remains withdrawn as visual proof, with originals preserved.

**Review continuation only; do not merge the full Home candidate.** Anonymous Light Contrast, broader current-composition acceptance, iOS 18, regular-width fraction layout, physical accessibility and full-ticket/production readiness remain open. No measured tennis accuracy, physical-device or launch-completion claim is made.
