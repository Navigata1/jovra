# Caption option acknowledgment — bounded test correction

Issue #600 tracks the sole caption failure in [#595 attempt 1](https://github.com/Navigata1/jovra/actions/runs/46536776399), exact `447d7a0f`: 109 XCTest cases with one failure, plus 209 passing Swift Testing cases. The original immediate selected-option assertion failed after reopening a new captioned VFR item. That run remains failed.

The model and caption test bytes on base `751d07d1` match the failing head. A diagnostic retaining the immediate assertion passed all four host methods; the new item was initially `.unknown` with the requested option already selected, then became `.readyToPlay`. This host did not reproduce the immediate nil and does not establish a lost-preference product defect.

Exact test source `dc16d7d2` observes the actual expected option on the specific ready item and group before the existing On/Off assertions. It preserves both delayed backend replies, latest preference, old-player refusal, and original NotNil/Nil checks. Off additionally requires readiness so an initially empty selection is not accepted by itself. There is no product change, arbitrary sleep, repeated run, or increased timeout.

Validation on macOS 27.2, Xcode 27.2 / Swift 6.4.2: four methods passed (8.656 s). A copied-model mutation removing preference storage failed the focused method with seven assertions, including both exact-option timeouts and the original retained-preference assertion. The mutation was limited to the host copy and then restored; repository product bytes never changed. The historical harness initially failed compilation before tests because its dependency list omitted JovraVision; that setup failure is retained separately.

The accompanying JSON pins raw logs/source receipts. These are host class results, not fresh older-toolchain hosted, simulator, rendering, physical-device or full Replay proof. Fresh exact-head CI is still required; #595 is held while red.
