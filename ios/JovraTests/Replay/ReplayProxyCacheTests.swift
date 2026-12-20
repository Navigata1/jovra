import Foundation
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

/// W2-04: Replay's frame-step proxy lives in the session's own `cache/` folder, the next Replay open reuses it
/// instead of encoding it again, and purging the session deletes it.
final class ReplayProxyCacheTests: XCTestCase {
    @MainActor
    func testTheProxyLivesInTheSessionCacheIsReusedByTheNextOpenAndGoesWithThePurge() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let id = try await library.importFile(source, playerName: "P")
        let opens = ProxyFolderRecorder()
        let model = ReplayPlaybackModel(sampleMedia: nil, openController: opens.open)
        let cache = try await library.recordingFolder(id).appendingPathComponent("cache", isDirectory: true)

        await model.open(library: library, session: id)
        XCTAssertEqual(model.state, .ready)
        XCTAssertEqual(opens.folders.compactMap { $0?.standardizedFileURL }, [cache.standardizedFileURL],
                       "the proxy folder is the session's cache folder, not the app-wide Caches folder")
        let first = try XCTUnwrap(model.controller)
        await first.seek(toFrame: 60)
        await first.buildProxy()
        XCTAssertEqual(first.proxyState, .ready)
        let built = try proxyFiles(in: cache)
        XCTAssertEqual(built.count, 1)
        let identity = try inode(of: try XCTUnwrap(built.first))
        model.close()
        await first.waitForProxy()
        XCTAssertEqual(try proxyFiles(in: cache), built, "closing Replay keeps a proxy that fits the budget")

        await model.open(library: library, session: id)
        let second = try XCTUnwrap(model.controller)
        XCTAssertFalse(second === first)
        await second.seek(toFrame: 60)
        await second.buildProxy()
        XCTAssertEqual(second.proxyState, .ready, "a rebuild under the same name would fail; ready means reused")
        XCTAssertEqual(try proxyFiles(in: cache), built)
        XCTAssertEqual(try inode(of: built[0]), identity, "the second open reuses the very same file")
        model.close()
        await second.waitForProxy()

        try await library.trash(id)
        try await library.purge(id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: built[0].path), "purging the session deletes its proxy")
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
    }

    /// Earlier builds left a whole-segment proxy per open in the app's Caches folder. Only those files go.
    func testEarlierBuildsProxiesInCachesAreRemovedAndNothingElse() throws {
        let caches = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: caches) }
        let legacy = "JOVRA-Proxy-\(UUID().uuidString).proxy.mov"
        try Data(count: 64).write(to: caches.appendingPathComponent(legacy))
        try Data("keep".utf8).write(to: caches.appendingPathComponent("com.apple.thumbnail.cache"))
        try FileManager.default.createDirectory(at: caches.appendingPathComponent("JOVRA-Proxy-folder.proxy.mov"),
                                                withIntermediateDirectories: false)

        XCTAssertEqual(ReplayPlaybackModel.removeLegacyProxies(in: caches), [legacy])
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: caches.path)),
                       ["com.apple.thumbnail.cache", "JOVRA-Proxy-folder.proxy.mov"])
    }

    private func proxyFiles(in folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".proxy.mov") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func inode(of url: URL) throws -> UInt64 {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? UInt64)
    }
}

/// Records the proxy folder Replay hands the real frame-accurate player, then opens it unchanged.
@MainActor
private final class ProxyFolderRecorder {
    private(set) var folders: [URL?] = []

    func open(_ url: URL, _ proxies: URL?, _ saved: SessionSegmentRotationDegrees?) async throws -> PlaybackController {
        folders.append(proxies)
        return try await PlaybackController.open(url: url, proxyDirectory: proxies, savedRotation: saved)
    }
}
