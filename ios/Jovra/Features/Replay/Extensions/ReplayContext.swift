/// What Replay's extension points know about the moment on screen. Later tickets read it; none edits ReplayScreen.
struct ReplayContext: Equatable, Sendable {
    var session: SessionID
    /// The playhead in session time (milliseconds, timescale 1000), the clock points and marks use.
    var time: MediaTime
    /// The point at the playhead, if any.
    var point: PointID?
    var isSample: Bool

    static func time(sessionMs: Int) -> MediaTime {
        MediaTime(value: Int64(max(0, sessionMs)), timescale: 1_000)
    }
}
