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
        print("Audio preflight: starting the output engine")
        try engine.start()
        print("Audio preflight: output engine started")
        let played = expectation(description: "The simulator played the silent buffer through its output device")
        // Older AVFAudio SDKs do not annotate this callback as Sendable. It runs on the
        // audio completion queue even though XCTest started the probe on the main actor.
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { @Sendable _ in
            played.fulfill()
        }
        player.play()
        print("Audio preflight: waiting for the played-back buffer")
        await fulfillment(of: [played], timeout: 8)
    }
}
#endif
