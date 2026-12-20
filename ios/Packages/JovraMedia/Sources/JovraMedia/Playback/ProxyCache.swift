import CryptoKit
import Darwin
import Foundation
import JovraCore

/// The frames a frame-step proxy covers: a window around the playhead, never the whole segment.
///
/// Backward steps happen near where the player stopped, so the window leans backward: most of it lies before the
/// playhead. It slides to keep its size at either end of the clip, and `maximumFrames` caps high frame rates, so
/// the encode and the file stay small whatever the recording's length.
public struct ProxyWindowPolicy: Equatable, Sendable {
    public let secondsBefore: Int
    public let secondsAfter: Int
    public let maximumFrames: Int

    /// Replay's window: 10 s before the playhead and 2 s after it, at most 1,440 frames (6 s at 240 fps).
    public static let replay = ProxyWindowPolicy(secondsBefore: 10, secondsAfter: 2, maximumFrames: 1_440)

    public init(secondsBefore: Int, secondsAfter: Int, maximumFrames: Int) {
        precondition(secondsBefore >= 0 && secondsAfter >= 0 && maximumFrames > 0, "A proxy window needs a size")
        self.secondsBefore = secondsBefore
        self.secondsAfter = secondsAfter
        self.maximumFrames = maximumFrames
    }

    /// The window around `playhead` inside a clip of `frameCount` frames. Never empty for a non-empty clip.
    public func frames(around playhead: Int, frameCount: Int, frameRate: FrameRate) -> ClosedRange<Int> {
        guard frameCount > 0 else { return 0...0 }
        let seconds = secondsBefore + secondsAfter
        let span = seconds * frameRate.frames / frameRate.perSeconds
        let size = max(1, min(maximumFrames, span, frameCount))
        // The playhead itself is always inside, so at most `size - 1` frames lie before it.
        let before = seconds > 0 ? min(size - 1, size * secondsBefore / seconds) : 0
        let head = min(max(playhead, 0), frameCount - 1)
        let upper = min(frameCount - 1, max(0, head - before) + size - 1)
        return max(0, upper - size + 1)...upper
    }
}

/// The identity of an original as its proxy depends on it: the file (inode, size and modification time), the frame
/// clock and the saved turn baked into the proxy. Any change gives a new key, so a stale proxy is never reused.
public struct ProxyKey: Hashable, Sendable {
    /// Sixteen hex digits of a SHA-256 over the identity; part of the proxy's file name.
    public let digest: String

    /// Bumped whenever the proxy's encoding changes, so older files are never mistaken for current ones.
    static let format = "frame-step-proxy/1"

    /// Throws when `original` is not a regular file (a link is never followed).
    public init(original: URL, frameRate: FrameRate, savedRotation: SessionSegmentRotationDegrees?) throws {
        var metadata = stat()
        guard original.isFileURL, lstat(original.path, &metadata) == 0,
              metadata.st_mode & S_IFMT == S_IFREG else { throw ShortGOPProxyError.readFailed }
        let identity = [
            Self.format, "\(ShortGOPProxy.maximumDimension)", original.lastPathComponent,
            "\(metadata.st_ino)", "\(metadata.st_size)",
            "\(metadata.st_mtimespec.tv_sec).\(metadata.st_mtimespec.tv_nsec)",
            "\(frameRate.frames)/\(frameRate.perSeconds)", savedRotation.map { "\($0.rawValue)" } ?? "-",
        ].joined(separator: "\n")
        digest = SHA256.hash(data: Data(identity.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

/// The frame-step proxies kept in one folder. Replay uses the session's `cache/` folder, so purging the session
/// deletes them with it. A proxy is named by its original's key and frame window, so a later open finds it again
/// instead of encoding it twice; eviction keeps the folder within a byte budget, least recently used first.
///
/// Only names this cache writes are ever touched (and the UUID names earlier builds wrote); other files and links
/// in the folder are left alone. Every change goes through the folder's pinned descriptor.
public struct ProxyCache: Sendable {
    public let directory: URL

    /// About eight 12 s windows of 1280-pixel video at the encoder's average bit rate (computed, not measured).
    public static let defaultByteBudget: Int64 = 64 * 1_024 * 1_024

    static let prefix = "frame-step-"
    static let legacyPrefix = "JOVRA-Proxy-"
    static let suffix = ".proxy.mov"

    public init(directory: URL) { self.directory = directory }

    static func name(for key: ProxyKey, frames: ClosedRange<Int>) -> String {
        "\(prefix)\(key.digest)-\(frames.lowerBound)-\(frames.upperBound)\(suffix)"
    }

    static func isProxyName(_ name: String) -> Bool {
        name.hasSuffix(suffix) && (name.hasPrefix(prefix) || name.hasPrefix(legacyPrefix))
    }

    /// The frame window a name published for `key` covers, or nil for any other name.
    static func frames(of name: String, key: ProxyKey) -> ClosedRange<Int>? {
        let head = "\(prefix)\(key.digest)-"
        guard name.hasPrefix(head), name.hasSuffix(suffix) else { return nil }
        let bounds = name.dropFirst(head.count).dropLast(suffix.count).split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2, let lower = Int(bounds[0]), let upper = Int(bounds[1]),
              String(lower) == bounds[0], String(upper) == bounds[1], lower >= 0, lower <= upper else { return nil }
        return lower...upper
    }

    /// The windows published for `key`, read from the folder's names alone (nothing is opened).
    func windows(for key: ProxyKey) throws -> [ClosedRange<Int>] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).compactMap { Self.frames(of: $0, key: key) }
    }

    /// A published proxy of `key` that covers `frame`, reopened under the same custody rules as a fresh one and marked
    /// as just used. A file that fails those rules is removed so a new proxy can take its name.
    func reuse(_ key: ProxyKey, covering frame: Int) throws -> ShortGOPProxy? {
        let folder = try ProxyDirectory(directory)
        let candidates = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .compactMap { name in Self.frames(of: name, key: key).map { (name, $0) } }
            .filter { $0.1.contains(frame) }
            .sorted { $0.0 < $1.0 }
        for (name, frames) in candidates {
            do {
                try folder.reopenPublished(name)
                return ShortGOPProxy(url: directory.appendingPathComponent(name), frameCount: frames.count,
                                     firstFrame: frames.lowerBound)
            } catch {
                folder.removeEntry(name)
            }
        }
        return nil
    }

    /// Removes one proxy this cache named (a link of that name is removed, never followed).
    func remove(_ name: String) {
        guard Self.isProxyName(name), let folder = try? ProxyDirectory(directory) else { return }
        folder.removeEntry(name)
    }

    /// Deletes the least recently used proxies until the rest fit `budget` bytes. Names in `keeping` (the proxy in
    /// use) are never deleted, even over budget. Returns the deleted names, oldest first.
    @discardableResult
    public func evict(budget: Int64, keeping: Set<String> = []) throws -> [String] {
        let folder = try ProxyDirectory(directory)
        var entries: [(name: String, bytes: Int64, used: timespec)] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) where Self.isProxyName(name) {
            guard let metadata = folder.regularFile(name) else { continue }
            entries.append((name, Int64(metadata.st_size), metadata.st_mtimespec))
        }
        entries.sort { ($0.used.tv_sec, $0.used.tv_nsec, $0.name) < ($1.used.tv_sec, $1.used.tv_nsec, $1.name) }
        var total = entries.reduce(Int64(0)) { $0 + $1.bytes }
        var removed: [String] = []
        for entry in entries where total > budget && !keeping.contains(entry.name) {
            guard folder.removeEntry(entry.name) else { continue }
            total -= entry.bytes
            removed.append(entry.name)
        }
        return removed
    }
}
