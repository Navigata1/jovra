import Darwin
import Foundation
import JovraBenchmark
import JovraCore
@testable import JovraMedia
import Testing

/// W2-04: the frame-step proxy is keyed by its original, reused across opens, limited to a window around the
/// playhead and evicted against a size budget.
@Suite("Frame-step proxy cache", .serialized)
struct ShortGOPProxyCacheTests {
    let catalog = MediaFixtureCatalog.repository()

    // MARK: Window

    @Test(arguments: [FrameRate(frames: 24), .fps30, FrameRate(frames: 30_000, perSeconds: 1_001), .fps60, .fps120, .fps240])
    func theWindowIsBoundedWhateverTheClipLength(rate: FrameRate) {
        let policy = ProxyWindowPolicy.replay
        let hour = 3_600 * rate.frames / rate.perSeconds
        for frameCount in [1, 2, 120, 480, hour] {
            for playhead in [0, frameCount / 3, frameCount / 2, frameCount - 1] {
                let window = policy.frames(around: playhead, frameCount: frameCount, frameRate: rate)
                #expect(window.count <= ProxyWindowPolicy.replay.maximumFrames)
                #expect(window.contains(playhead))
                #expect(window.lowerBound >= 0 && window.upperBound < frameCount)
            }
        }
        // A whole hour is never encoded: the window holds at most 12 s.
        let middle = policy.frames(around: hour / 2, frameCount: hour, frameRate: rate)
        #expect(middle.count == min(12 * rate.frames / rate.perSeconds, ProxyWindowPolicy.replay.maximumFrames))
    }

    @Test
    func theWindowLeansBackwardAndSlidesInsideTheClip() {
        let policy = ProxyWindowPolicy.replay
        // 60 fps: 10 s before the playhead, the playhead, and the rest of 12 s after it.
        #expect(policy.frames(around: 10_000, frameCount: 216_000, frameRate: .fps60) == 9_400...10_119)
        // Near the start the window keeps its size by reaching further forward.
        #expect(policy.frames(around: 30, frameCount: 216_000, frameRate: .fps60) == 0...719)
        // Near the end it reaches further back.
        #expect(policy.frames(around: 215_999, frameCount: 216_000, frameRate: .fps60) == 215_280...215_999)
        // 240 fps is capped by frames, not seconds: 1,440 frames is 6 s.
        #expect(policy.frames(around: 100_000, frameCount: 864_000, frameRate: .fps240) == 98_800...100_239)
    }

    // MARK: Windowed encode

    @Test
    func aWindowedProxyHoldsOnlyItsFramesAndEachDecodesAsItself() async throws {
        let truth = try catalog.truth(id: "frameCounter/fc-240")
        let directory = try privateFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let staged = try await ShortGOPProxy.encode(from: catalog.mediaURL(for: truth), into: directory,
                                                    frameRate: .fps240, frames: 300...359, name: "window.proxy.mov")
        let proxy = try await staged.publish(expectedFrameCount: 60)
        #expect(proxy.url.lastPathComponent == "window.proxy.mov")
        #expect(proxy.frames == 300...359)
        let stepper = try ProxyBackwardStepper(proxy: proxy, frameRate: .fps240)
        for index in stride(from: 359, through: 300, by: -1) {
            let frame = try await stepper.frame(at: index)
            #expect(frame.index == index)
            #expect(try FrameCode.read(from: LumaPlane(image: frame.image), truth: truth) == index)
        }
        await #expect(throws: FramePlaybackError.outOfRange) { try await stepper.frame(at: 299) }
        await #expect(throws: FramePlaybackError.outOfRange) { try await stepper.frame(at: 360) }
    }

    // MARK: Identity

    @Test
    func theKeyFollowsTheOriginalsIdentityRateAndTurn() throws {
        let workspace = try privateFolder()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let original = workspace.appendingPathComponent("segment-0001.mp4")
        try FileManager.default.copyItem(at: catalog.mediaURL(for: catalog.truth(id: "frameCounter/fc-060")), to: original)
        let key = try ProxyKey(original: original, frameRate: .fps60, savedRotation: nil)
        #expect(try ProxyKey(original: original, frameRate: .fps60, savedRotation: nil) == key)
        #expect(try ProxyKey(original: original, frameRate: .fps60, savedRotation: .value90) != key)
        #expect(try ProxyKey(original: original, frameRate: .fps30, savedRotation: nil) != key)
        // A different file at the same path (a replaced original) is a different original.
        try FileManager.default.removeItem(at: original)
        try FileManager.default.copyItem(at: catalog.mediaURL(for: catalog.truth(id: "frameCounter/fc-240")), to: original)
        #expect(try ProxyKey(original: original, frameRate: .fps60, savedRotation: nil) != key)
        #expect(throws: (any Error).self) {
            try ProxyKey(original: workspace.appendingPathComponent("missing.mp4"), frameRate: .fps60, savedRotation: nil)
        }
    }

    // MARK: Reuse across opens

    @Test
    @MainActor
    func aSecondOpenReusesTheProxyOnItsFirstBackwardStep() async throws {
        let truth = try catalog.truth(id: "frameCounter/fc-240")
        let directory = try privateFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try await PlaybackController.open(url: catalog.mediaURL(for: truth), proxyDirectory: directory)
        await first.seek(toFrame: 400)
        await first.buildProxy()
        try #require(first.proxyState == .ready)
        let built = try proxyFiles(in: directory)
        try #require(built.count == 1)
        let identity = try inode(of: built[0])
        first.close()
        await first.waitForProxy()

        let second = try await PlaybackController.open(url: catalog.mediaURL(for: truth), proxyDirectory: directory)
        defer { second.close() }
        var encoded = false
        second.beforeProxyHandoff = { _, _ in encoded = true }
        #expect(second.proxyState == .none, "nothing is decoded or built just by opening")
        await second.seek(toFrame: 400)
        await second.step(byCount: -1)
        let still = try #require(second.still, "the first backward step of the second open already uses the proxy")
        #expect(still.index == 399)
        #expect(try FrameCode.read(from: LumaPlane(image: still.image), truth: truth) == 399)
        #expect(second.proxyState == .ready)
        await second.waitForProxy()
        #expect(!encoded, "the second open never encodes")
        #expect(try proxyFiles(in: directory) == built)
        #expect(try inode(of: built[0]) == identity, "the very same file, not a rebuilt one")
    }

    @Test
    @MainActor
    func aProxyThatNoLongerDecodesIsReplacedNotReused() async throws {
        let truth = try catalog.truth(id: "frameCounter/fc-060")
        let directory = try privateFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try catalog.mediaURL(for: truth)
        let key = try ProxyKey(original: url, frameRate: .fps60, savedRotation: nil)
        let name = ProxyCache.name(for: key, frames: 0...119)
        let damaged = directory.appendingPathComponent(name)
        try Data("not a movie".utf8).write(to: damaged, options: .withoutOverwriting)
        #expect(chmod(damaged.path, 0o600) == 0)

        let controller = try await PlaybackController.open(url: url, proxyDirectory: directory)
        defer { controller.close() }
        await controller.seek(toFrame: 100)
        await controller.buildProxy()
        #expect(controller.proxyState == .ready)
        await controller.step(byCount: -1)
        let still = try #require(controller.still)
        #expect(try FrameCode.read(from: LumaPlane(image: still.image), truth: truth) == 99)
        #expect(try proxyFiles(in: directory).map(\.lastPathComponent) == [name])
        #expect(try Data(contentsOf: damaged) != Data("not a movie".utf8))
    }

    // MARK: Window and eviction in the controller

    @Test
    @MainActor
    func aStepOutsideTheWindowBuildsANewWindowAndTheBudgetEvictsTheOldOne() async throws {
        let truth = try catalog.truth(id: "frameCounter/fc-240")
        let directory = try privateFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let controller = try await PlaybackController.open(url: catalog.mediaURL(for: truth), proxyDirectory: directory,
                                                           slowBackwardStep: .zero)
        controller.proxyWindow = ProxyWindowPolicy(secondsBefore: 10, secondsAfter: 2, maximumFrames: 60)
        controller.proxyByteBudget = 1
        await controller.seek(toFrame: 400)
        await controller.step(byCount: -1)
        await controller.waitForProxy()
        try #require(controller.proxyState == .ready)
        let firstWindow = try proxyFiles(in: directory)
        try #require(firstWindow.count == 1)
        await controller.step(byCount: -1)
        #expect(controller.still?.index == 398, "inside the window the proxy serves the step")

        await controller.seek(toFrame: 100)
        await controller.step(byCount: -1)
        #expect(controller.currentFrame == 99)
        await controller.waitForProxy()
        #expect(controller.proxyState == .ready)
        let secondWindow = try proxyFiles(in: directory)
        #expect(secondWindow.count == 1, "over budget, only the proxy in use is kept")
        #expect(secondWindow != firstWindow)
        #expect(try FileManager.default.attributesOfItem(atPath: secondWindow[0].path)[.size] as? Int ?? 0 > 1)
        await controller.step(byCount: -1)
        let still = try #require(controller.still, "the new window serves steps around the new playhead")
        #expect(try FrameCode.read(from: LumaPlane(image: still.image), truth: truth) == 98)

        controller.close()
        await controller.waitForProxy()
        #expect(try proxyFiles(in: directory).isEmpty, "closing Replay evicts down to the budget")
    }

    @Test
    @MainActor
    func closingKeepsWhatFitsTheBudget() async throws {
        let truth = try catalog.truth(id: "frameCounter/fc-060")
        let directory = try privateFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let controller = try await PlaybackController.open(url: catalog.mediaURL(for: truth), proxyDirectory: directory)
        await controller.buildProxy()
        try #require(controller.proxyState == .ready)
        controller.close()
        await controller.waitForProxy()
        #expect(try proxyFiles(in: directory).count == 1, "the default budget keeps a proxy for the next open")
    }

    // MARK: Eviction

    @Test
    func evictionRemovesLeastRecentlyUsedProxiesOnlyAndNeverOtherFiles() throws {
        let directory = try privateFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let names = ["frame-step-0000000000000000-0-9.proxy.mov", "JOVRA-Proxy-\(UUID().uuidString).proxy.mov",
                     "frame-step-1111111111111111-0-9.proxy.mov"]
        for (offset, name) in names.enumerated() {
            let url = directory.appendingPathComponent(name)
            try Data(count: 100).write(to: url)
            let stamp = Date(timeIntervalSince1970: 1_000_000 + Double(offset) * 60)
            try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        }
        try Data("keep".utf8).write(to: directory.appendingPathComponent("poster.jpg"))
        let outside = try privateFolder()
        defer { try? FileManager.default.removeItem(at: outside) }
        try Data(count: 100).write(to: outside.appendingPathComponent("target.mov"))
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("frame-step-link-0-9.proxy.mov"),
                                                   withDestinationURL: outside.appendingPathComponent("target.mov"))

        let cache = ProxyCache(directory: directory)
        #expect(try cache.evict(budget: 250) == [names[0]], "the oldest goes first, until the rest fit")
        #expect(try cache.evict(budget: 0, keeping: [names[2]]) == [names[1]], "the proxy in use stays")
        #expect(try cache.evict(budget: 0) == [names[2]])
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)) ==
                ["poster.jpg", "frame-step-link-0-9.proxy.mov"])
        #expect(FileManager.default.fileExists(atPath: outside.appendingPathComponent("target.mov").path),
                "a link is never followed")
    }

    // MARK: Helpers

    private func privateFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("jovra-proxy-cache-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        return url
    }

    private func proxyFiles(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".proxy.mov") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func inode(of url: URL) throws -> UInt64 {
        try #require(FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? UInt64)
    }
}
