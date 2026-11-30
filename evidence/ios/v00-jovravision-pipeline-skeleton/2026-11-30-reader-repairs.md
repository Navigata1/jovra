# V00 reader and cache repairs — 2026-11-30

Tested source `f4cd235a47a83ff7f859175715520133576705de`, composed with main `945c0112a09c66307f47ddb6e856598a6276b796`.

The public reader now streams each input into a cancellation-aware SHA-256 fingerprint at open, so equal-size different footage does not reuse stale analysis. Each downstream finished output and carried checkpoint binds the complete declared upstream output bytes. The suggestion converter remembers IDs emitted in the same batch, preventing duplicate log IDs while retaining reviewed-point protection and contiguous sequences.

The exact current-main package passed **35 tests across six suites** (2.612 seconds) with `swift test --package-path ios/Packages/JovraVision --jobs 2 --no-parallel` on local Swift 6.4. Six small host controls exercised the actual Foundation launch parser: four isolated library modes, V00 analyzer plus T18 profile/record arguments, and exact unknown-mode refusal. Three conflict files passed Swift syntax checks. These host controls do not execute the app's store registration.

Actual failures remain retained: equal-size synthetic red/blue footage reused old observations; changed upstream input produced stale finished `[10,20]` or resumed `[10,30]` instead of `[20,40]`; duplicate candidates emitted four events and `ScoringError.duplicateId`. The initial duplicate-test compiler mistake ran zero tests and is separately recorded. Corrected public controls pass. The independent color probe also confirms the reused blue workspace now equals fresh-blue observations rather than old red observations.

The earlier source `f6d19ca` passed [hosted Xcode 16.4](https://github.com/Navigata1/jovra/actions/runs/46444416336): Core 30 XCTest plus 190 Swift Testing; Media 1 XCTest plus 227 reported Swift Testing with three optional private-footage cases skipped; Vision 30 Swift Testing; app 61 XCTest plus 182 Swift Testing. Its app command selected `JovraTests`, so UI tests were compiled, **not executed**. This is historical proof of that head, not proof of these later repairs.

T20 fresh/facets/demo isolation, T18 profile launch arguments, and V00 relaunchable/relaunch test libraries are all preserved. Fresh exact-head hosted compilation/app tests and scoped native verification remain gates. Original historical screenshots and failures remain unchanged. Content identity binds stable bytes read at open, not arbitrary mutation after open. This does not establish general workspace custody, physical behavior, production analysis accuracy, registered production models, or completion of V00.

The adjacent JSON records source identity, literal results, retained-failure distinctions and raw-log digests without private paths or user footage.
