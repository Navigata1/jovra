@preconcurrency import AVFoundation
import Foundation
import JovraBenchmark
@testable import JovraMedia
import Testing

@MainActor
@Suite("Video playback when audio output fails", .serialized)
struct PlaybackAudioRecoveryTests {
    let catalog = MediaFixtureCatalog.repository()

    @Test
    func anAudioOutputFailureKeepsTheOriginalVideoPlayable() async throws {
        let truth = try catalog.truth(id: "fixtureCamera/fixture-camera")
        let url = try catalog.mediaURL(for: truth)
        var attempts = 0
        let controller = try await PlaybackController.open(url: url) { candidate in
            attempts += 1
            try await requireSilentPlayerReady(candidate)
        }
        defer { controller.close() }
        #expect(attempts == 2)
        #expect(controller.url == url)
        #expect(controller.frameCount == truth.video.frameCount)
        #expect(controller.isPlayingWithoutSound)
        #expect(controller.player.isMuted)
        let displayed = DisplayedFrame(controller, truth: truth)
        await controller.seek(toFrame: 31)
        #expect(try await displayed.code(controller) == 31)
        let originalAudio = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
        #expect(originalAudio.count == 1)
    }

    @Test
    func undecodablePictureIsReportedAsUnreadable() async throws {
        let url = try catalog.mediaURL(for: catalog.truth(id: "import/ffv1-unsupported"))
        await #expect(throws: PlaybackOpenError.unreadable) {
            _ = try await PlaybackController.open(url: url)
        }
    }

    @Test
    func unsuccessfulSecondAttemptReportsTheFailureOnce() async throws {
        let url = try catalog.mediaURL(for: catalog.truth(id: "fixtureCamera/fixture-camera"))
        var attempts = 0
        do {
            _ = try await PlaybackController.open(url: url) { _ in
                attempts += 1
                throw PlaybackOpenError.unreadable
            }
            Issue.record("An unusable video-only player must not open")
        } catch {
            #expect(error as? PlaybackOpenError == .unreadable)
        }
        #expect(attempts == 2)
    }

    @Test
    func healthyAudioKeepsItsSoundAndTrack() async throws {
        let url = try catalog.mediaURL(for: catalog.truth(id: "fixtureCamera/fixture-camera"))
        let controller = try await PlaybackController.open(url: url)
        defer { controller.close() }
        #expect(!controller.isPlayingWithoutSound)
        #expect(!controller.player.isMuted)
        let item = try #require(controller.player.currentItem)
        let audio = try await item.asset.loadTracks(withMediaType: .audio)
        #expect(audio.count == 1)
    }

    @Test
    func cancellationDuringReplacementCannotStartEitherPlayer() async throws {
        let url = try catalog.mediaURL(for: catalog.truth(id: "fixtureCamera/fixture-camera"))
        var firstPlayer: AVPlayer?
        var replacement: PlaybackController?
        let opening = Task {
            try await PlaybackController.open(url: url) { candidate in
                if firstPlayer == nil {
                    firstPlayer = candidate.player
                    throw PlaybackOpenError.unreadable
                }
                replacement = candidate
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        if case .failure(let error) = await opening.result {
            #expect(error is CancellationError)
        } else {
            Issue.record("Cancelled recovery returned a controller")
        }
        let original = try #require(firstPlayer)
        let closed = try #require(replacement)
        #expect(original !== closed.player)
        #expect(original.currentItem == nil)
        closed.play()
        #expect(!closed.isPlaying)
        #expect(closed.player.rate == 0)
    }

    @available(macOS 15, iOS 18, *)
    @Test
    func recoveryPreservesTheVideoTrackStartAndDisplayedFrame() async throws {
        let truth = try catalog.truth(id: "fixtureCamera/fixture-camera")
        let source = AVURLAsset(url: try catalog.mediaURL(for: truth))
        let inputVideo = try #require(try await source.loadTracks(withMediaType: .video).first)
        let inputAudio = try #require(try await source.loadTracks(withMediaType: .audio).first)
        let shifted = AVMutableComposition()
        let video = try #require(shifted.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        let audio = try #require(shifted.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        let offset = CMTime(value: 1, timescale: 2)
        try video.insertTimeRange(try await inputVideo.load(.timeRange), of: inputVideo, at: offset)
        try audio.insertTimeRange(try await inputAudio.load(.timeRange), of: inputAudio, at: .zero)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("jovra-muted-\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let export = try #require(AVAssetExportSession(asset: shifted, presetName: AVAssetExportPresetPassthrough))
        try await export.export(to: url, as: .mov)
        let controller = try await PlaybackController.open(url: url, awaitReadiness: requireSilentPlayerReady)
        defer { controller.close() }
        #expect(controller.player.currentTime() == offset)
        let displayed = DisplayedFrame(controller, truth: truth)
        await controller.seek(toFrame: 15)
        #expect(try await displayed.code(controller) == 15)
        #expect(controller.frameCount == truth.video.frameCount)
    }

    private func requireSilentPlayerReady(_ candidate: PlaybackController) async throws {
        let item = try #require(candidate.player.currentItem)
        let audio = try await item.asset.loadTracks(withMediaType: .audio)
        if !audio.isEmpty { throw PlaybackOpenError.unreadable }
        let deadline = ContinuousClock.now + .seconds(5)
        while item.status == .unknown && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(item.status == .readyToPlay)
    }
}
