# Loop readout settlement — #593

`setLoop` paused playback and queued positioning at A, but reconciled the readout in a separate task. `await controller.settle()` only awaited the seek queue, so a caller could return with frame 80 displayed while the real paused player remained at 5.

[Hosted RED](https://github.com/Navigata1/jovra/actions/runs/46527545113) at `b6306afa` retained that exact mismatch in the unchanged active-loop test. Both Playback files match the fresh-main base `18a63266`.

The new public-controller regression at test-only `d311bb69` produced eight stale 80 readouts after settlement; actual player time and independently decoded fixture frame remained 5. It uses a lower-priority loop request, a held external seek and higher-priority settled callers. The observed RED demonstrates the race; the entry counter alone is not a general scheduler proof. No sleep or assertion was added to turn a failure into a pass.

Exact source `3c2f940e` stores the existing loop reconciliation task. Public settlement awaits that task after the seek queue, then checks generation and idle again; close still releases queued waiters. The unchanged new regression passed 1/0. The complete serial Media package passed **228 Swift Testing tests in 36 suites + 1 XCTest**, zero failures (283.124s + 3.249s), including the original hosted-failing test and existing successful-loop, supersession, clear, pause/rate, close and proxy controls.

The JSON binds source/fixture/log SHA256 values and commands. Builds used isolated scratch, one job and explicit no-parallel scheduling. The compiler was Apple Swift 6.4.2 on macOS 27.2. Existing unhandled README-resource and native-build-engine deprecation warnings remain recorded. Native engine selection changes no source or assertion.

Independent Spec and Standards source/focused reviews accepted `3c`. Raw failures and full results stay private; no footage or private paths are published. This lane used no simulator or physical device. Fresh exact-head hosted checks, including the older compiler, remain required. No full #16 or hardware acceptance is claimed. Runtime proof stays bound to `3c`, rather than the later evidence-only publication commit.
