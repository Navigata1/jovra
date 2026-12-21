# ADR-0033: Rally-only viewing in Replay seeks over the original; RallyComposition is for export

Status: Proposed on 2026-12-20 by T33 (issue #35, PR #672). The lead or the founder accepts or reverses it before
#672 merges. If accepted, it amends the first behaviour bullet of `docs/spec/screens.md` N7 ("Toggle on →
`RallyComposition`") for viewing inside Replay only. Exports are unchanged.

## Context

N7 says turning **Rally only** on plays a `RallyComposition`, and issue #35 expects T33 to play the composition
that T32 built. `RallyComposition` (JovraMedia) is an `AVMutableComposition` cut from a `RallyOnlyPlan`. It has its
own timeline, and `RallyComposition.sessionTimeMs(atCompositionTime:)` maps a composition time back to session time.

Everything else on the Replay screen runs on the original's clock:

- `PlaybackController` (T14) keeps the playhead as a frame index of the original. That index drives exact frame
  stepping, chase seeking while scrubbing, the A–B loop and the short-GOP proxy for backward steps.
- The scoreboard, the point card, the event timeline and point correction all read session time from that playhead.
- A skipped-time chip ("+0:42") plays the skipped stretch once. That stretch is not in the composition.

`PlaybackController` opens local files only. Playing the composition would need a second item, a second clock
for every frame tool, and a way back to the original for every chip and for "Show all footage".

## Decision

1. **Viewing.** With Rally only on, Replay keeps playing the original through `PlaybackController`.
   `RallyOnlyModel` checks the playhead about every 33 ms while the video plays. When the playhead enters skipped
   time, the model seeks it to the start of the next clip and plays on. After the last clip, it pauses.
   While the video is paused, the model waits for playback to start, looking again at most once a second.
2. **Export.** `RallyComposition` stays the path for the condensed export (N7's "Whole match · rally only", not
   built yet). Viewing and export cut from the same `RallyOnlyPlan`, built from the session document, so they
   agree.
3. **What stays exact.** Frame steps, scrubbing, the loop, the proxy, the scoreboard and point correction keep
   working with Rally only on, with no second clock. "Show all footage" turns off the skipping only, and a chip
   plays its stretch from the original. Roll and clip changes rebuild the plan at once. Point corrections rebuild
   it from the session document the next time Rally only is turned on (hard rule 4).

## Consequences

- **Each skipped stretch costs one seek.** Expect a short pause in the picture and the sound at each jump. A
  composition would play without that pause. The length of the pause on an iPhone is **device-pending**, and it
  is likely longer on long-GOP HEVC originals than on the synthetic sample.
- **Overshoot.** Because the check runs about every 33 ms, up to about two frames of skipped time (at 60 fps), plus
  the seek's own latency, can show before a jump.
- **No new player.** Replay keeps one player, and T14's frame tools need no change.

## When to revisit

Switch viewing to the composition if a hardware check of the demo shows either of these:

- a jump that is clearly visible to a player watching normally, or
- a sound dropout at a jump.

The switch would give `PlaybackController` a composition item and a piece map (built on
`RallyComposition.sessionTimeMs(atCompositionTime:)`). Frame tools and chips would then go back to the original.
