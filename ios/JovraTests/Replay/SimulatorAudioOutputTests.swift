#if targetEnvironment(simulator)
@preconcurrency import AVFoundation
import XCTest

/// Exercise the simulator output device before UI playback tests. The short buffer is silent.
@MainActor
final class SimulatorAudioOutputTests: XCTestCase {
    func testSilentBufferReachesAudioOutput() async throws {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
        buffer.frameLength = buffer.frameCapacity
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        samples.update(repeating: 0, count: Int(buffer.frameLength))

        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        defer { player.stop(); engine.stop() }
        try engine.start()
        let played = expectation(description: "The simulator played the silent buffer through its output device")
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in played.fulfill() }
        player.play()
        await fulfillment(of: [played], timeout: 8)
    }
}
#endif
