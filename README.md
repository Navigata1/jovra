# JOVRA Tennis

**See your game.** JOVRA records your tennis, finds the points that matter, shows metrics you can
trust, and keeps your video yours. Every number says where it came from (manual, estimated, reviewed or
validated), originals are saved on your device first, and recording never waits on analysis, the
network or an account.

iOS comes first (SwiftUI, AVFoundation, Vision), then Android (Kotlin, Jetpack Compose, CameraX,
Media3). The two apps share contracts, not code (see `docs/adr/0001`).

## Status

JOVRA is in development. The iOS app records and saves sessions locally, imports footage through Files, opens saved sessions in the Library, and supports point corrections and clip or data export. Simulator tests have exercised that recording-to-export journey on iPhone, iPhone Duo and iPad. Physical camera interruption and recovery, the signed iPhone workflow and analysis accuracy are separate release checks.

The active implementation checkpoint lists merged work, test results by device, open regressions and the next tickets. Automatic analysis and the subsequent Android, watch and Studio work follow the iPhone acceptance criteria. [Implementation checkpoint](https://github.com/Navigata1/jovra/issues/3#issuecomment-7285074395) · [iPhone and analysis gates](docs/adr/0031-automatic-analysis-in-v1-and-iphone-first.md)

## Run it

Requirements: Xcode 26 with an iOS 26 simulator, and XcodeGen (`brew install xcodegen`).

```sh
scripts/ios/generate.sh      # creates ios/Jovra.xcodeproj
open ios/Jovra.xcodeproj     # run the Jovra scheme on an iPhone simulator
scripts/ios/test.sh          # package tests + app unit tests
scripts/ios/ui-test.sh       # UI smoke test, screenshots to evidence/ios/<ticket>/
```

See `docs/DEVELOPING.md` for the toolchain, simulator choice and derived-data hygiene, and
`CLAUDE.md` for the project's hard rules.

## Contact

hello@islanddevcrew.com

© Island Development Crew
