import AVFoundation
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

final class CaptureSetupSaveTests: XCTestCase {
    func testSetupPlayerDetailsSurviveARealRecordingAndLibraryReopen() async throws {
        var setup = SessionSetup()
        setup.me = .init(id: "returning-me", name: "  Taylor  ", handedness: .left, backhand: .oneHanded)
        setup.opponent = .init(id: "recent-opponent", name: "Casey", handedness: .right, backhand: .twoHanded)
        setup.firstServer = .opponent
        setup.myTeamStartsNear = false
        var choices = try XCTUnwrap(CaptureSetupChoices(setup))
        // Framing still permits editing names and the toss without dropping the selected players' details.
        choices.playerB = "  Casey renamed  "
        let restored = try JSONDecoder().decode(CaptureSetupChoices.self, from: JSONEncoder().encode(choices))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let clock = VirtualCaptureClock()
        let camera = FixtureCamera(url: try fixtureURL(), duration: CMTime(value: 1, timescale: 1), clock: clock)
        let engine = CaptureEngine(source: camera, clock: clock, sink: library)
        _ = try await engine.prepare(CaptureRecordingPlan.defaultPreset, microphone: .notRequested)
        let id = try await library.createCapture(restored.seed, mode: camera.mode)
        try await engine.start(sessionID: id.rawValue, folder: library.recordingFolder(id))
        try await camera.waitUntilFinished()
        _ = try await engine.stop()
        let reopened = try LocalCaptureLibrary(root: root)
        let saved = try await reopened.load(id)
        XCTAssertEqual(saved.players, [
            .init(id: "returning-me", displayName: "Taylor", handedness: .left, backhand: .oneHanded, isSelf: true),
            .init(id: "recent-opponent", displayName: "Casey renamed", handedness: .right, backhand: .twoHanded, isSelf: false),
        ])
        XCTAssertEqual(saved.sides?.A, ["returning-me"])
        XCTAssertEqual(saved.sides?.B, ["recent-opponent"])
        XCTAssertEqual(saved.match?.toss.firstServer, "recent-opponent")
        XCTAssertEqual(saved.match?.toss.startingEnds, .init(A: .far, B: .near))
        XCTAssertEqual(saved.original?.state, .saved)
        XCTAssertEqual(saved.sample?.synthetic, true)
        let original = try await reopened.fileURL(id, relativePath: XCTUnwrap(saved.recording.segments.first).file.path)
        let info = try await MediaProbe.probe(original)
        XCTAssertEqual(info.video?.isDecodable, true)
    }

    private func fixtureURL() throws -> URL {
        if let path = ProcessInfo.processInfo.environment["JOVRA_CAPTURE_FIXTURE"] {
            return URL(fileURLWithPath: path)
        }
        return try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
    }
}
