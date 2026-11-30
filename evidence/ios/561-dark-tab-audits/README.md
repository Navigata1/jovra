# Five dark tab smoke tests (#561)

The dark sweep now consists of five independently named tests, each starting and
terminating the app. The tab comes from its existing `ShellTab` identifier. Every
case retains the original brand check, label, heading, selection, minimum 44 pt
width and height, screenshot name, and scrolling accessibility audit with `.all`.
A timeout fails the dark case immediately. Existing audit masks, issue handling,
viewport coverage and settled-position behavior are retained.

## Verification

Tested source `e53c63c2b97e79f58c757c65df5f30ba20f0ca2f` on main
`35e425adc30155e33f68b8d0dd248b0f3f9ea464` passed five selected tests with
zero failures, skips or expected failures on one newly created, uniquely named
JOVRA iPhone Duo simulator. Xcode 27.2 build 27B52 used the specialized iOS 27.2
Duo runtime build 24B91016s. Parallel testing was disabled. There was one invocation
and no timeout fallback. Each case launched the app once and no test added player
names or seeded the library. The five original screenshot names are retained here.

The run monitored internal free space every three seconds with a 9.5 GiB stop floor;
minimum free space was 18.47 GiB. The owned simulator was verified and shut down
after the raw result and screenshots were retained. Its exact new identity and shutdown
state were then checked again before deletion. All other device identities and the
complete simulator pair inventory were preserved.

All twelve copied sample and camera clips matched their committed decoded hashes.
Swift syntax and diff checks passed. The localization script passed 32 localization
tool tests and 19 iOS tool tests, with zero literal, copy or catalog ownership findings.
An additional standalone discovery command omitted the required Python import root
and failed before the recovery-helper tests loaded. That attempt remains in the
private receipt directory. The correct command had already passed through the
localization script.

The raw logs retain the initial simulator migration warning, the SDK build-number
parser warning, and duplicate system accessibility-loader class warnings. The later
five-test result passed; no causal claim is drawn from those warnings.

`receipt.json` binds the tested source, raw-log digests, counts and screenshots.
Raw xcresult, commands, monitor data and complete logs are retained privately.
This is focused dark-tab simulator evidence. It does not establish full-suite or
three-other-simulator stress reliability, physical accessibility or the separate
T20 library acceptance. Light, system-appearance and AX5 tours keep their prior
behavior and were not rerun here. Issue #561's earlier failures remain recorded.

## Reproduction

Run `scripts/ios/ui-test.sh` with one `-only-testing` argument for each selector
listed in `receipt.json`, using a dedicated JOVRA simulator and its own DerivedData.
The old `testEveryTabInDarkAppearance` selector is replaced by those five methods.
