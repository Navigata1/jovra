import JovraCore

/// Why a clip opened from a point starts on the whole segment instead of the point.
enum PointClipProblem: Error, Equatable, Sendable {
    /// No point in the session's current fold has this id (it was deleted, or the id is stale).
    case notFound
    /// The point has no stored start and end.
    case untimed
    /// The point starts in a gap or outside every complete segment.
    case outsideRecording
}

/// The range Save clip opens on for one point (screen spec S10, "Clip range sheet"): the point's own start and end
/// widened by its pre-roll and post-roll, and kept inside the one segment that holds the point's start, because an
/// export never crosses a gap. The rolls follow the rally-only plan's precedence (story 195): the clip's own rolls,
/// then the session's Playback settings, then 1.5 s before and 2.5 s after.
struct PointClip: Equatable, Sendable {
    /// The effective point id from the session's fold.
    let pointID: String
    /// 1-based position among the session's points ("Point 42").
    let number: Int
    /// The point's own stored times.
    let pointRange: MediaRange
    let segmentID: String
    /// `pointRange` with its rolls, inside the segment.
    let range: MediaRange

    /// Points are read from one fold of the current log (hard rule 4), so a corrected point is found by either its
    /// effective id or the id of the event that created it.
    static func resolve(_ id: PointID, document: SessionDocument,
                        segments: [SessionSegment]) -> Result<PointClip, PointClipProblem> {
        guard document.match != nil, let timeline = try? ScoringEngine.fold(ScoringInput(session: document)) else {
            return .failure(.notFound)
        }
        let points = ReplayPointIndex(document: document, timeline: timeline).points
        guard let point = points.first(where: { $0.id == id.rawValue }) ?? points.first(where: { $0.originID == id.rawValue }) else {
            return .failure(.notFound)
        }
        guard let start = point.startMs, let end = point.endMs, end >= start else { return .failure(.untimed) }
        guard let segment = segments.first(where: { start >= $0.startMs && start < $0.startMs + $0.durationMs }) else {
            return .failure(.outsideRecording)
        }
        let segmentEnd = segment.startMs + segment.durationMs
        let widened = rolled(target: RallyTarget(targetId: point.originID, startMs: start, endMs: min(end, segmentEnd)),
                             rolls: document.rallyPlayback, recordingEndMs: segmentEnd)
        let from = max(segment.startMs, widened.fromMs)
        let to = min(segmentEnd, max(widened.toMs, from + NativeExportModel.minimumLengthMs))
        return .success(PointClip(pointID: point.id, number: point.number, pointRange: MediaRange(fromMs: start, toMs: end),
                                  segmentID: segment.id, range: MediaRange(fromMs: from, toMs: to)))
    }

    /// One target through `RallyOnlyPlan`, so Save clip and rally-only playback can never disagree about rolls. A
    /// clip deselected in the Rallies list leaves rally-only playback, not the player's own request to save it, and
    /// rolls outside the schema's range fall back to the defaults rather than failing the sheet.
    private static func rolled(target: RallyTarget, rolls: SessionRallyPlayback?, recordingEndMs: Int) -> MediaRange {
        var included = rolls
        included?.clips = rolls?.clips?.map { clip in
            SessionRallyPlaybackClipsItem(targetId: clip.targetId, preRollMs: clip.preRollMs, postRollMs: clip.postRollMs)
        }
        for candidate in [included, nil] {
            if let range = (try? RallyOnlyPlan.build(targets: [target], rolls: candidate, durationMs: recordingEndMs))?.ranges.first?.range {
                return range
            }
        }
        return MediaRange(fromMs: target.startMs, toMs: target.endMs)
    }
}
