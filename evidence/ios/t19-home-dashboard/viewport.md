# Home viewport and navigation verification

At a2efb2b9, integrated with b4dd6c7b, the focused simulator run passed 20 tests in system light and 20 in system dark with zero failures and zero skips in each result bundle. This is a focused check, not the full app suite.

A populated initial viewport in system light reproduced an unnamed contrast finding. Selectively removing nearby content did not resolve it. Replacing the custom label style on View all with an explicit title and chevron removed the finding while preserving the control's accessible name and navigation to Sessions. The practice and sample states keep the initial viewport covered.

To repeat the localization check, compare codex/t19-combined-viewport directly against origin/main using scripts/l10n/check.sh with BRANCH and BASE set. The earlier comparison against ticket/t19-home-dashboard also included six unrelated catalogs already on main. Do not modify those catalogs or relax ownership.
