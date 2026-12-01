# Score and Sample labels at large text sizes

The accessibility header squeezed Sample into **Sam-ple** beside the score. At the measured 342-point content width, the actual Sample badge was 166×110.33 points instead of its natural 205.67×59.33. Test-only `ca172bd4` reproduced three failures in one native test; the synthetic hosted-window image was independently viewed.

Product `2a779023` retains a fitting horizontal row and otherwise stacks the existing labels above the picture at accessibility sizes. Normal overlays, declared fonts/text-size caps, wording, semantics, player, zoom and tasks remain unchanged. Final source `a48c47cc` passed **four focused native tests, zero failures/skips/expected failures, in 5.769 seconds**. Sample now occupies its full one-line size below the unchanged score. The final image requires the matching AVPlayerLayer ready and a successful native draw, and shows the same immutable synthetic recording. The earlier layout-only pass had a black loading picture and remains separately qualified.

The 466-point compact-badge and 900-point actual-Replay-caption controls prove component proposals, not iPad or full-window visibility. The natural-width fitting row may pack its trailing label differently. The 342-point normal-text control retains its horizontal overlay and 16:9 picture.

The **original unmodified Duo CoreFlow failed once, 0/1/0/0**, with anonymous Replay `textClipped` before Export. **#596 remains unresolved**; no package or export acceptance is claimed. After-run checks confirmed the saved synthetic original's bytes unchanged, schema/reference/canonical validity, five decision events and independent A 2/4, B 2/4 statistics. This is saved-session custody, not a full-flow pass.

The first test compile failure and later capacity interruption remain preserved. The same-source build resumed only after recoverable owned-worktree archival restored capacity; no disk floor or audit assertion was relaxed. The exact Duo was returned to initial Light/Shutdown, not deleted. Raw bundles/products remain private; this receipt contains synthetic images and relative references/hashes. No physical-device, actual VoiceOver-gesture, independent displayed-frame oracle or full T28 acceptance is asserted. Fresh exact-head hosted checks remain required.

![Original split word](s08-2026-11-30-video-sample-wrap-red.png)
![Whole Sample below the score](s09-2026-11-30-video-sample-wrap-green.png)

Publication composes current main `1eaebb06` cleanly. VideoSurface, badge/score/font dependencies, the four layout tests, original CoreFlow and audit helper remain byte-identical to tested `a48c47cc`; native results are not reassigned to the publication head. Fresh hosted checks cover this integration.
