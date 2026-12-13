# Replay timeline endpoint height

The endpoint row now reserves the actual monospaced caption text height, keeping the previous 18pt and 44pt minimums. Tick times, horizontal placement, marker hit regions, scrub mapping, semantics and audit policy are unchanged.

On the real 342pt synthetic component, unchanged assertions fail for xxxLarge and AX5 on `97c78f86` (1 pass, 2 failures), then pass all three sizes on `25b86256` (3 passes, no failures or skips). Natural rows grow from 18 to 23pt and from 44 to 52.667pt; the following readout moves down 5 and 8.667pt. Large stays unchanged.

The oversized AX line boxes are distinct from painted ink. Direct native-image measurement found only one antialiased pixel row (50 pixels, one-third point) outside the old xxxLarge allocation; AX5 painted ink already fit, and no missing or colliding glyphs were observed. The fix retains identical endpoint ink and encloses it within the natural row. Before/after images are synthetic component renders, not the original full-screen audit.

![Before: xxxLarge endpoint allocation](s10-2026-11-30-timeline-xxxlarge-before.png)

![After: xxxLarge natural endpoint allocation](s11-2026-11-30-timeline-xxxlarge-after.png)

The initial marker-lookup setup failures and binding/signature deadline refusals are retained separately. Native products remain bound to `25b86256`; the conflict-free current-main composition adds only unrelated Overview changes. Original Duo CoreFlow and fresh hosted checks remain pending. This does not identify or resolve the anonymous Replay finding in #596, nor the separate Home findings in #562/#581. Physical-device, VoiceOver gesture, AudioGraph playback and horizontal long-clock behavior are unverified.
