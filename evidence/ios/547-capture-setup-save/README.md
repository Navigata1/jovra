# Capture setup save evidence

Issue #547. Tested source `1373aa0c0cecdab74ca99075a03a086cd5aba4f2`, based on main `35e425adc30155e33f68b8d0dd248b0f3f9ea464`.

Capture choices preserve the setup players' identities, handedness and backhands through Codable restoration and save. Edited framing names remain authoritative, and the toss uses the retained identity. Missing optional details in old choices keep the previous neutral defaults.

## Retained checks

- Initial test-only `1d8830d` stopped at a zero-test XCTest async-autoclosure compile error. Corrected test-only `7d6846f` executed the real synthetic capture, saved its original and reopened the library, then failed four assertions for players, sides and first server. The minimal player change `02e2db9` passed that same test.
- Exact `1373aa0` passed 13 serial macOS host XCTest methods. Four new methods cover seven scenarios, alongside nine unchanged choices, text-boundary and library methods. The host target compiles exact app setup/library sources against the actual core/media packages.
- Exact `1373aa0` passed five hosted app XCTest methods on iPad Pro 11-inch (M5), iOS 27.2 build 24B8117. The finalized XCResult reports five passed, zero failed and zero skipped, and Xcode exited zero. This includes the actual `NativeCaptureCoordinator` save/reopen test. The other four methods save through the actual `CaptureEngine` and `LocalCaptureLibrary` APIs.
- The same generated synthetic 1080p60 source is recorded at requested 60 and 30 fps. Saved dimensions, rational frame rate, full decoded counts and every frame's PTS are checked. An audio-bearing fixture proves the granted/on, off and denied/on outcomes using saved tracks and metadata. Each saved session is reopened through a new library instance.
- The committed fixture camera matched its rendered frame ground truth and the bundled app bytes. Debug SampleMedia was skipped for this focused app run. The synthetic fixture camera was included. Source review accepted both Standards and Spec for this bounded change.
- Raw logs, source manifests, XCResult and storage samples remain privately retained. `receipt.json` records source and log hashes. The earlier zero-launch mount-preflight failure and premature read of the still-open XCResult remain retained with those private receipts.

## Repository reproduction

On an approved, available simulator, generate the project and run the focused app tests serially. Both synthetic source generation and the saved-file assertions are in the repository test source.

```sh
scripts/ios/generate.sh
xcodebuild test -project ios/Jovra.xcodeproj -scheme Jovra \
  -destination "id=$SIMULATOR_ID" -jobs 2 -parallel-testing-enabled NO \
  -derivedDataPath "$BUILD_ROOT/DerivedData" -resultBundlePath "$BUILD_ROOT/Focused.xcresult" \
  -only-testing:JovraTests/CaptureSetupSaveTests \
  -only-testing:JovraTests/NativeCaptureCoordinatorTests \
  CODE_SIGNING_ALLOWED=NO JOVRA_SKIP_SAMPLE_MEDIA=YES
```

The checks inject explicit permission states and synthetic video at the source boundary. Actual permission prompts, physical-camera presets/audio, full capture UI, interruptions and endurance still need their separate gates. Issue #547 stays open for physical evidence.
