# Corrected audit matrix: native acceptance remains held

This records actual simulator tests at source `c6df977c030622a5568f87447d384744ce4ffdb1` (code `ee3a04e3`). It does not transfer their runtime outcome to later source. The later public `f5f4f66d` adds only the independently reviewed `@MainActor` annotation. No private diagnostic test is included in that public source.

| Separate configuration | Passed | Failed | Skipped | Finding |
|---|---:|---:|---:|---|
| Policy controls | 11 | 0 | 0 | Native policy controls |
| System Light | 0 | 2 | 0 | Anonymous Contrast in real Demo and default System smoke |
| System Dark | 2 | 0 | 0 | Real Demo and default System smoke |
| Shared Sessions/Files | 2 | 0 | 0 | Dark Sessions audit and synthetic Files import/save/rotate/Library acknowledgement |
| AX5 and fraction | 1 | 1 | 0 | AX5 timeout; complete fraction and dismissal passed |

All configurations used iPhone 17 Pro / iOS 27.2 simulator build 24B8117. No expected failures were recorded. AX5's original `.all` timed out with Code−56, followed by the unchanged helper's existing contrast fallback, which also timed out. No assertion was rerun to obtain a pass. A premature result read refused before finalization; the finalized result was then read without rerunning any test.

The actual pre-audit AX5 chart image shows the full plot and Wk 1/Wk 4 labels; the next-step card is fully visible. Those pixels do not clear the failed audit. The fraction image shows its full title, 67%, 40 of 60, wrapped definition and Sample badge; native dismissal passed separately in the same fraction case. The Dark Demo image contains visible Sample data. The Light Demo failure has visible Sample labels, while the default System smoke failure has no visible Sample. Neither anonymous finding identifies a culprit or proves a common cause.

![System Light Demo anonymous Contrast](s04-2026-11-30-system-light-demo-anonymous-red.png)
![Default System Light anonymous Contrast](s05-2026-11-30-system-light-default-anonymous-red.png)
![AX5 trend before timeout](s06-2026-11-30-ax5-trend-before-timeout.png)
![AX5 steps before timeout](s07-2026-11-30-ax5-steps-before-timeout.png)
![Complete fraction presentation](s08-2026-11-30-fraction-contained.png)
![System Dark Demo](s09-2026-11-30-system-dark-demo.png)

The original system appearance was restored. Fresh identity and pairing checks confirmed the same owned simulator was shut down and preserved. Internal minimum sampled free space was 11.673 GiB, with 25.060 GiB on the external build image; no storage guard stopped these tests. Raw results, logs and device identifiers remain private. The adjacent JSON binds all source, finalized result, log and image hashes. Screens contain synthetic/Sample data only.

Subsequent public `f5f4f66d` completed 9/9 hosted checks. [Actual Xcode 16.4 run](https://github.com/Navigata1/jovra/actions/runs/46512975965) checked out synthetic merge `26399e7b` (main bb6 + f5), tree `c55eccdd`. Successful counts were Core 30 XCTest + 191 Swift Testing; Media 1 XCTest + 227 Swift Testing; Vision 35 Swift Testing; app 104 XCTest + 233 Swift Testing. Home UI tests and the audit helper compiled, but UI tests did not execute: the command selected `-only-testing:JovraTests`.

A separately retained private opt-in diagnostic at source 33 reproduced anonymous Contrast once and captured a full pre-audit hierarchy. XCTest aborted before its deferred post-capture, so it provides no motion comparison or causal attribution. Its additional AX reads can affect timing. That diagnostic remains outside this PR.

Original ee55/3b/747 findings, setup/storage interruptions, the withdrawn duplicate historical chart image, insufficient inner-frame proof and genuine fraction-clipping RED all remain separately attributed. Current native acceptance, #581 and #21 remain held: anonymous Light Contrast needs attribution and repair if supported; the original full AX5 audit gate remains pending. Current-main composition, broader suites, iOS 18, regular-width fraction behavior, physical VoiceOver Audio Graph playback and hardware/production readiness are not proved here.
