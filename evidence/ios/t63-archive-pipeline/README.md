# T63 (W1-04): archive, export and validate pipeline: evidence

Build Mac, Xcode 27.2, output on an external APFS volume (paths shown as `<worktree>` and `<external-volume>`).
No signing identity, no team, no App Store Connect credentials were used. Nothing was signed, exported, validated or
uploaded.

| File | What it shows |
|---|---|
| `archive-unsigned-run.log` | `scripts/ios/archive.sh --output ...` on the committed tree: free space before and after, project generation, `render.py --check --set sample`, `xcodebuild archive` (Release, generic iOS, `CODE_SIGNING_ALLOWED=NO`), the archive check, and the "unsigned archive build check only" verdict. Exit 0. |
| `archive-unsigned-first-run.log` | The same command earlier (cold DerivedData, uncommitted tree). Exit 0. |
| `archive-inspection.txt` | Independent reads of both archives: versions in the app and archive Info.plist, `iphoneos` arm64 Mach-O, not signed, no provisioning profile, 11 sample media files bundled, sizes. The second build number is larger than the first. |
| `build-info.json` | The record the script writes beside the archive (second run). |
| `archive-refusals.log` | Real refusals: no output location, placeholder team, invalid build number, half the credentials, free-space floor, an existing run folder, and (round 1 fix) a non-integer free-space floor (`0.5`, `7.5`, `1e3`, `abc`). None generated or built anything. |
| `unit-tests.log` | `scripts/ios/tests/test_archive.py`: 30 tests driving the script with fake `xcodebuild` and `xcrun` (also run by CI job `l10n`). |

Not proven here (needs the founder's team and credentials): the signed archive, `-exportArchive`, and
`xcrun altool --validate-app`.

The two archive runs used commit 4a628ef6. The next commit only makes a relative `--output` or `DERIVED_DATA`
absolute (covered by `test_a_relative_output_is_made_absolute`); the runs passed absolute paths.
