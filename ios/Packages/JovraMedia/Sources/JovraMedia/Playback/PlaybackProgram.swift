@preconcurrency import AVFoundation
import CoreMedia
import JovraCore

/// A cut of one original that `PlaybackController` plays in its place: an asset built from the original's own media
/// (a `RallyComposition` for rally-only playback, screens.md N7) and where each piece sits on both clocks. While it
/// plays, the controller's playhead stays a frame of the original, so the scoreboard, the timeline and the readout
/// keep the original's time.
public struct PlaybackProgram: @unchecked Sendable {
    public struct Piece: Equatable, Sendable {
        /// Where the piece starts on the original's clip clock (zero at its first video frame).
        public let clipStart: CMTime
        /// Where the piece starts in the program.
        public let programStart: CMTime
        public let duration: CMTime

        public init(clipStart: CMTime, programStart: CMTime, duration: CMTime) {
            self.clipStart = clipStart
            self.programStart = programStart
            self.duration = duration
        }

        var clipEnd: CMTime { CMTimeAdd(clipStart, duration) }
        var programEnd: CMTime { CMTimeAdd(programStart, duration) }
    }

    public let asset: AVAsset
    /// In program order, which is also clip order.
    public let pieces: [Piece]

    public init(asset: AVAsset, pieces: [Piece]) {
        self.asset = asset
        self.pieces = pieces
    }

    /// The program's length: the sum of its pieces.
    public var duration: CMTime { pieces.last?.programEnd ?? .zero }

    /// The program time that shows clip time `time`. Time between pieces moves on to the start of the next piece;
    /// nil after the last piece.
    public func programTime(atClipTime time: CMTime) -> CMTime? {
        guard let piece = pieces.first(where: { CMTimeCompare(time, $0.clipEnd) < 0 }) else { return nil }
        guard CMTimeCompare(time, piece.clipStart) > 0 else { return piece.programStart }
        return CMTimeAdd(piece.programStart, CMTimeSubtract(time, piece.clipStart))
    }

    /// The clip time on screen at program time `time`; the last piece's end at or past the program's end.
    public func clipTime(atProgramTime time: CMTime) -> CMTime? {
        guard let last = pieces.last else { return nil }
        guard CMTimeCompare(time, last.programEnd) < 0 else { return last.clipEnd }
        guard let piece = pieces.last(where: { CMTimeCompare($0.programStart, time) <= 0 }) else {
            return pieces.first?.clipStart
        }
        return CMTimeAdd(piece.clipStart, CMTimeSubtract(time, piece.programStart))
    }
}

public extension PlaybackProgram {
    /// The pieces of a rally-only composition built from one original that starts at `sessionOffsetMs` on the
    /// session clock. Nil when no piece comes from that original.
    init?(rally: RallyComposition, sessionOffsetMs: Int) {
        let pieces = rally.pieces.compactMap { piece -> Piece? in
            let clipMs = piece.sessionRange.fromMs - sessionOffsetMs
            guard clipMs >= 0 else { return nil }
            return Piece(clipStart: CMTime(value: Int64(clipMs), timescale: 1_000), programStart: piece.compositionStart,
                         duration: piece.duration)
        }
        guard !pieces.isEmpty, pieces.count == rally.pieces.count else { return nil }
        self.init(asset: rally.composition, pieces: pieces)
    }
}
