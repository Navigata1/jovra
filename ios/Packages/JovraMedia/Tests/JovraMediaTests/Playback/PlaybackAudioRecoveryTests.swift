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
            let item = try #require(candidate.player.currentItem)
            let audio = try await item.asset.loadTracks(withMediaType: .audio)
            if !audio.isEmpty { throw PlaybackOpenError.unreadable }
            let deadline = ContinuousClock.now + .seconds(5)
            while item.status == .unknown && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(item.status == .readyToPlay)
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

}
