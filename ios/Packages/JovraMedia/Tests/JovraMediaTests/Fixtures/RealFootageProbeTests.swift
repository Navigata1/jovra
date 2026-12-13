import Foundation
import JovraCore
import JovraMedia
import Testing

/// MediaProbe on Jon's private phone originals and excerpts (docs/fixtures/real-footage.md). The files are
/// never in the repository or CI; each test is skipped, with the reason, when its file is absent. Set
/// JOVRA_REAL_MEDIA_DIR (originals) and JOVRA_EXCERPTS_DIR (excerpts) to opt in locally.
@Suite("MediaProbe on private real footage (skipped when absent)")
struct RealFootageProbeTests {
    static func fixture(_ key: String, name: String) -> URL? {
        guard let directory = ProcessInfo.processInfo.environment[key], !directory.isEmpty else { return nil }
        let file = URL(fileURLWithPath: directory).appendingPathComponent(name)
        return FileManager.default.isReadableFile(atPath: file.path) ? file : nil
    }

    static let sep29 = fixture("JOVRA_REAL_MEDIA_DIR", name: "20260929_170141.mp4")
    static let oct04 = fixture("JOVRA_REAL_MEDIA_DIR", name: "20261004_125549.mp4")
    static let excerpt = fixture("JOVRA_EXCERPTS_DIR", name: "match-feb2024-14m00s-2min-720p30.mp4")

    /// Android 13 HEVC originals: ~30 fps variable frame rate (ffprobe r_frame_rate 30/1, average 29.98).
    @Test("Sep 29 phone original: 30 fps, variable frame rate",
          .enabled(if: sep29 != nil, "real footage absent: 20260929_170141.mp4 (set JOVRA_REAL_MEDIA_DIR)"))
    func sep29Original() async throws {
        let url = try #require(Self.sep29)
        let video = try #require(try await MediaProbe.probe(url).video)
        #expect(video.codec == .hevc)
        #expect(video.frameRate == .fps30)
        #expect(video.isVariableFrameRate)
    }

    @Test("Oct 4 phone original: 30 fps, variable frame rate",
          .enabled(if: oct04 != nil, "real footage absent: 20261004_125549.mp4 (set JOVRA_REAL_MEDIA_DIR)"))
    func oct04Original() async throws {
        let url = try #require(Self.oct04)
        let video = try #require(try await MediaProbe.probe(url).video)
        #expect(video.codec == .hevc)
        #expect(video.frameRate == .fps30)
        #expect(video.isVariableFrameRate)
    }

    @Test("constant-frame-rate excerpt: 30 fps, constant",
          .enabled(if: excerpt != nil, "real footage absent: match-feb2024-14m00s-2min-720p30.mp4 (set JOVRA_EXCERPTS_DIR)"))
    func cfrExcerpt() async throws {
        let url = try #require(Self.excerpt)
        let video = try #require(try await MediaProbe.probe(url).video)
        #expect(video.frameRate == .fps30)
        #expect(!video.isVariableFrameRate)
    }
}
