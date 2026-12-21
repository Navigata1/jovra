@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import JovraBenchmark
import JovraCore
@testable import JovraMedia
import Testing

/// A program (rally-only playback's `RallyComposition`, N7) plays in place of the original while the playhead stays
/// on the original's frames, and the frame tools go back to the original.
@MainActor
@Suite("PlaybackController playing a program", .serialized)
struct PlaybackProgramTests {
    let catalog = MediaFixtureCatalog.repository()

    private static func ms(_ value: Int) -> CMTime { CMTime(value: Int64(value), timescale: 1_000) }

    /// Three points in the 2 s fc-060 clip, widened by 0.1 s each side: [200, 600), [900, 1300), [1700, 2000), which
    /// are frames 12–35, 54–77 and 102–119 at 60 fps.
    private static func plan() throws -> RallyOnlyPlan {
        try RallyOnlyPlan.build(
            targets: [RallyTarget(targetId: "a", startMs: 300, endMs: 500), RallyTarget(targetId: "b", startMs: 1_000, endMs: 1_200),
                      RallyTarget(targetId: "c", startMs: 1_800, endMs: 2_000)],
            rolls: SessionRallyPlayback(preRollMs: 100, postRollMs: 100), durationMs: 2_000)
    }

    private static let kept: [ClosedRange<Int>] = [12...35, 54...77, 102...119]

    private func openWithProgram() async throws -> (PlaybackController, GroundTruth, PlaybackProgram) {
        let truth = try catalog.truth(id: "frameCounter/fc-060")
        let url = try catalog.mediaURL(for: truth)
        let controller = try await PlaybackController.open(url: url)
        let rally = try await RallyComposition.build(plan: Self.plan(), sources: [RallySource(url: url, sessionStartMs: 0)])
        let program = try #require(await controller.program(from: rally, sessionOffsetMs: 0))
        return (controller, truth, program)
    }

    private func waitUntil(_ condition: () -> Bool, seconds: Int = 4) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(4)) }
    }

    @Test("clip time and program time map both ways; time between pieces moves on to the next piece")
    func mapping() {
        let program = PlaybackProgram(asset: AVMutableComposition(), pieces: [
            .init(clipStart: Self.ms(200), programStart: .zero, duration: Self.ms(400)),
            .init(clipStart: Self.ms(900), programStart: Self.ms(400), duration: Self.ms(400)),
        ])
        #expect(program.duration == Self.ms(800))
        #expect(program.programTime(atClipTime: .zero) == .zero)
        #expect(program.programTime(atClipTime: Self.ms(300)) == Self.ms(100))
        #expect(program.programTime(atClipTime: Self.ms(700)) == Self.ms(400), "a gap plays on from the next piece")
        #expect(program.programTime(atClipTime: Self.ms(1_000)) == Self.ms(500))
        #expect(program.programTime(atClipTime: Self.ms(1_300)) == nil, "nothing after the last piece")
        #expect(program.clipTime(atProgramTime: Self.ms(100)) == Self.ms(300))
        #expect(program.clipTime(atProgramTime: Self.ms(450)) == Self.ms(950))
        #expect(program.clipTime(atProgramTime: Self.ms(900)) == Self.ms(1_300), "the end holds the last piece's end")
    }

    @Test("a rally composition's pieces move onto the clip clock of the original it was cut from")
    func piecesFromARallyComposition() async throws {
        let truth = try catalog.truth(id: "frameCounter/fc-060")
        let url = try catalog.mediaURL(for: truth)
        // The original starts 5 s into the session.
        let plan = try RallyOnlyPlan.build(targets: [RallyTarget(targetId: "a", startMs: 5_300, endMs: 5_500)],
                                           rolls: SessionRallyPlayback(preRollMs: 100, postRollMs: 100), durationMs: 7_000)
        let rally = try await RallyComposition.build(plan: plan, sources: [RallySource(url: url, sessionStartMs: 5_000)])
        let program = try #require(PlaybackProgram(rally: rally, sessionOffsetMs: 5_000))
        #expect(program.pieces.map(\.clipStart) == [Self.ms(200)])
        #expect(PlaybackProgram(rally: rally, sessionOffsetMs: 6_000) == nil, "cut from another original")
    }

    @Test("playing a program skips the time between its pieces and stops at the end of the last")
    func playsOnlyThePieces() async throws {
        let (controller, truth, program) = try await openWithProgram()
        defer { controller.close() }
        let displayed = DisplayedFrame(controller, truth: truth)
        await controller.seek(toFrame: 42, precision: .exact) // 0.7 s: between the first two pieces
        controller.setProgram(program)
        #expect(!controller.isShowingProgram, "a paused original stays until play")
        controller.play()
        var observed: [Int] = []
        try await waitUntil {
            observed.append(controller.currentFrame)
            return controller.programEnds > 0
        }
        #expect(controller.programEnds == 1)
        #expect(controller.isShowingProgram)
        #expect(!controller.isPlaying)
        #expect(controller.currentFrame == 119)
        let played = observed.drop { $0 == 42 }
        #expect(played.first.map { $0 >= 54 } == true, "play started at the next piece, not in the gap: \(played.prefix(3))")
        let outside = played.filter { frame in !Self.kept.contains { ($0.lowerBound - 1)...($0.upperBound + 1) ~= frame } }
        #expect(outside.isEmpty, "the playhead never showed skipped time: \(outside)")

        await controller.step(byCount: -1)
        #expect(!controller.isShowingProgram, "a frame step goes back to the original")
        #expect(controller.currentFrame == 118)
        #expect(try await displayed.code(controller) == 118)

        controller.play()
        try await waitUntil { controller.programEnds > 1 }
        #expect(controller.programEnds == 2, "play goes back to the program and plays it out")
        #expect(controller.isShowingProgram)
        #expect(controller.currentFrame == 119)
    }

    @Test("pausing keeps the program's frame and a seek lands exactly on the original")
    func pauseThenSeek() async throws {
        let (controller, truth, program) = try await openWithProgram()
        defer { controller.close() }
        let displayed = DisplayedFrame(controller, truth: truth)
        controller.setProgram(program)
        controller.play()
        try await waitUntil { controller.currentFrame >= 60 }
        controller.pause()
        let paused = controller.currentFrame
        #expect(controller.isShowingProgram)
        #expect(Self.kept.contains { $0 ~= paused }, "paused inside a piece: \(paused)")
        await controller.seek(toFrame: 90, precision: .exact)
        #expect(!controller.isShowingProgram)
        #expect(try await displayed.code(controller) == 90)
    }

    @Test("clearing the program while it plays goes on playing the original from the same frame")
    func clearingWhilePlaying() async throws {
        let (controller, _, program) = try await openWithProgram()
        defer { controller.close() }
        controller.setProgram(program)
        controller.play()
        try await waitUntil { controller.isShowingProgram && controller.player.rate != 0 }
        #expect(controller.isShowingProgram)
        controller.setProgram(nil)
        #expect(!controller.isShowingProgram)
        #expect(controller.program == nil)
        #expect(controller.isPlaying, "the video keeps playing")
        try await waitUntil { controller.player.rate != 0 }
        #expect(controller.player.rate == 1)
        controller.pause()
    }

    @Test("an A–B loop plays the original even with a program set")
    func aLoopPlaysTheOriginal() async throws {
        let (controller, _, program) = try await openWithProgram()
        defer { controller.close() }
        controller.setProgram(program)
        let loop = try #require(FrameLoop(start: 40, end: 50, frameCount: controller.frameCount))
        controller.setLoop(loop)
        await controller.settle()
        controller.play()
        try await waitUntil { !controller.loopWraps.isEmpty }
        controller.pause()
        #expect(!controller.isShowingProgram)
        #expect(controller.loopWraps.first?.restartedAt == 40)
    }
}
