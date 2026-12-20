@preconcurrency import AVFoundation
import CoreVideo
import Foundation
import JovraCore
import JovraMedia
import SwiftUI
import Testing
import UIKit
@testable import Jovra

/// W2-08: Save clip from a point opens on that point's range (its own start and end plus pre-roll and post-roll),
/// times read as m:ss with tenths and move in half-second nudges, and a large clip asks before it is written.
/// The end-to-end test exports the rendered 60 fps frame-counter fixture and reads the burned-in frame codes back.
@MainActor
@Suite("Save clip from a point", .serialized)
struct SaveClipPointRangeTests {
    // MARK: Opening from a point

    @Test(.enabled(if: frameCounter() != nil, "Frame-counter fixtures are not rendered"))
    func openingFromAPointExportsOnlyThatPointsFrames() async throws {
        let fixture = try await Self.fixture()
        defer { fixture.remove() }
        // The fixture is 2 s, so the session's Playback settings narrow the rolls to 0.5 s each (story 195).
        try await fixture.setSessionRolls(preRollMs: 500, postRollMs: 500)
        let model = NativeExportModel()

        await model.open(library: fixture.library, session: fixture.session, point: PointID(rawValue: fixture.first.id))
        #expect(model.error == nil)
        #expect(model.pointClip?.number == 1)
        #expect(model.pointClip?.pointRange == MediaRange(fromMs: 600, toMs: 900))
        #expect(model.range == MediaRange(fromMs: 100, toMs: 1_400), "600–900 ms widened by 0.5 s each side")
        await model.export()
        let first = try #require(model.package)
        let firstCodes = try await Self.frameCodes(first.clip)
        // 100 ms is frame 6 at 60 fps; 1,400 ms is frame 84, the first frame left out.
        #expect(firstCodes == Array(6...83), "only Point 1's padded frames: \(firstCodes)")
        #expect(first.videoFrames == 78)

        await model.open(library: fixture.library, session: fixture.session, point: PointID(rawValue: fixture.second.id))
        #expect(model.pointClip?.number == 2)
        #expect(model.range == MediaRange(fromMs: 1_000, toMs: 2_000), "the post-roll stops at the end of the segment")
        await model.export()
        let second = try #require(model.package)
        #expect(try await Self.frameCodes(second.clip) == Array(60...119))
        let saved = try await fixture.library.load(fixture.session)
        #expect(saved.exports?.filter { $0.kind == .clip }.map(\.range) == [
            MediaRange(fromMs: 100, toMs: 1_400), MediaRange(fromMs: 1_000, toMs: 2_000),
        ])
    }

    @Test(.enabled(if: frameCounter() != nil, "Frame-counter fixtures are not rendered"))
    func theDefaultRollsAreOneAndAHalfSecondsBeforeAndTwoAndAHalfAfterClampedToTheSegment() async throws {
        let fixture = try await Self.fixture()
        defer { fixture.remove() }
        let model = NativeExportModel()
        await model.open(library: fixture.library, session: fixture.session, point: PointID(rawValue: fixture.second.id))
        // 1,500 − 1,500 = 0; 1,800 + 2,500 is past the 2 s segment, so the clip ends at 2,000.
        #expect(model.range == MediaRange(fromMs: 0, toMs: 2_000))
        #expect(model.pointClip?.pointRange == MediaRange(fromMs: 1_500, toMs: 1_800))
        // A clip's own rolls beat the session's (RallyOnlyPlan): 0.2 s before, none after.
        try await fixture.setClipRolls(target: fixture.second.id, preRollMs: 200, postRollMs: 0)
        await model.open(library: fixture.library, session: fixture.session, point: PointID(rawValue: fixture.second.id))
        #expect(model.range == MediaRange(fromMs: 1_300, toMs: 1_800))
    }

    @Test(.enabled(if: frameCounter() != nil, "Frame-counter fixtures are not rendered"))
    func anUnknownPointOpensTheWholeSegmentAndSaysWhy() async throws {
        let fixture = try await Self.fixture()
        defer { fixture.remove() }
        let model = NativeExportModel()
        await model.open(library: fixture.library, session: fixture.session, point: PointID(rawValue: "launch-point"))
        #expect(model.pointClip == nil)
        #expect(model.pointProblem == .notFound)
        #expect(model.range == MediaRange(fromMs: 0, toMs: 2_000), "the whole segment, never a guessed range")
        #expect(model.canExport)

        await model.open(library: fixture.library, session: fixture.session)
        #expect(model.pointProblem == nil, "opened without a point there is nothing to explain")
        #expect(model.range == MediaRange(fromMs: 0, toMs: 2_000))
    }

    // MARK: Nudges

    @Test(.enabled(if: frameCounter() != nil, "Frame-counter fixtures are not rendered"))
    func nudgesMoveHalfASecondAndStayInsideTheSegment() async throws {
        let fixture = try await Self.fixture()
        defer { fixture.remove() }
        try await fixture.setSessionRolls(preRollMs: 500, postRollMs: 500)
        let model = NativeExportModel()
        await model.open(library: fixture.library, session: fixture.session, point: PointID(rawValue: fixture.first.id))
        #expect(model.range == MediaRange(fromMs: 100, toMs: 1_400))

        model.nudge(.start, by: NativeExportModel.nudgeMs)
        #expect(model.range == MediaRange(fromMs: 600, toMs: 1_400))
        model.nudge(.start, by: -NativeExportModel.nudgeMs)
        model.nudge(.start, by: -NativeExportModel.nudgeMs)
        #expect(model.range?.fromMs == 0, "never before the segment starts")
        #expect(!model.canNudge(.start, by: -NativeExportModel.nudgeMs))

        model.nudge(.end, by: NativeExportModel.nudgeMs)
        model.nudge(.end, by: NativeExportModel.nudgeMs)
        #expect(model.range?.toMs == 2_000, "never past the segment's end")
        #expect(!model.canNudge(.end, by: NativeExportModel.nudgeMs))

        for _ in 0..<10 { model.nudge(.end, by: -NativeExportModel.nudgeMs) }
        #expect(model.range == MediaRange(fromMs: 0, toMs: NativeExportModel.minimumLengthMs), "the end never passes the start")
        for _ in 0..<10 { model.nudge(.start, by: NativeExportModel.nudgeMs) }
        #expect(model.range == MediaRange(fromMs: 0, toMs: NativeExportModel.minimumLengthMs))

        model.usePointRange()
        #expect(model.range == MediaRange(fromMs: 100, toMs: 1_400), "Use point range restores the point's clip")
        model.select(try #require(model.selectedSegmentID))
        #expect(model.range == MediaRange(fromMs: 0, toMs: 2_000), "Use whole segment")
        #expect(model.pointClip != nil, "the point stays available to return to")
    }

    // MARK: Size warning

    @Test(.enabled(if: frameCounter() != nil, "Frame-counter fixtures are not rendered"))
    func aClipOverTheSizeThresholdAsksBeforeAnythingIsWritten() async throws {
        let fixture = try await Self.fixture()
        defer { fixture.remove() }
        let document = try await fixture.library.load(fixture.session)
        let bytes = try #require(document.recording.segments.first?.file.bytes)
        let model = NativeExportModel(largeClipBytes: bytes / 3)
        await model.open(library: fixture.library, session: fixture.session)
        // The whole 2 s segment is estimated at the original's own size.
        #expect(model.estimatedBytes == bytes)
        #expect(model.isLargeClip)

        await model.export()
        #expect(model.awaitingLargeClipConfirmation)
        #expect(model.package == nil)
        #expect(try await fixture.library.load(fixture.session).exports?.isEmpty != false, "nothing is written before the answer")
        model.cancelLargeClip()
        #expect(!model.awaitingLargeClipConfirmation)
        #expect(model.package == nil)

        await model.export()
        await model.confirmLargeClip()
        #expect(!model.awaitingLargeClipConfirmation)
        #expect(model.package != nil, "Create anyway writes the clip")

        // A quarter of the segment is under a third of its size and exports at once.
        for _ in 0..<3 { model.nudge(.end, by: -NativeExportModel.nudgeMs) }
        #expect(model.range == MediaRange(fromMs: 0, toMs: 500))
        #expect(!model.isLargeClip)
        await model.export()
        #expect(!model.awaitingLargeClipConfirmation)
        #expect(model.package?.videoFrames == 30)
    }

    // MARK: Time text and VoiceOver

    @Test func clipTimesReadAsMinutesSecondsAndTenths() {
        let english = Locale(identifier: "en_US")
        #expect(JovraFormat.clipTime(ms: 0, locale: english) == "0:00.0")
        #expect(JovraFormat.clipTime(ms: 1_500, locale: english) == "0:01.5")
        #expect(JovraFormat.clipTime(ms: 10_449, locale: english) == "0:10.4", "truncated, never rounded up")
        #expect(JovraFormat.clipTime(ms: 1_103_730, locale: english) == "18:23.7")
        #expect(JovraFormat.clipTime(ms: 3_723_500, locale: english) == "1:02:03.5")
        #expect(JovraFormat.clipTime(ms: -40, locale: english) == "0:00.0")
        #expect(JovraFormat.clipTime(ms: 10_449, locale: Locale(identifier: "de_DE")) == "0:10,4")
        #expect(JovraFormat.spokenClipTime(ms: 1_500, locale: english) == "1.5 seconds")
        #expect(JovraFormat.spokenClipTime(ms: 62_500, locale: english) == "1 minute, 2.5 seconds")
    }

    @Test func aTimeIsOneAdjustableElementThatMovesHalfASecondPerSwipe() async throws {
        #expect(Self.accessibilityEnabled)
        let box = TimeBox(ms: 1_500)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 200))
        window.rootViewController = UIHostingController(rootView: TimeHarness(box: box))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let root = try #require(window.rootViewController?.view)
        var found: NSObject?
        await waitFor { found = find("export.from", in: root); return found != nil }
        let element = try #require(found, "the start time is one accessibility element")
        #expect(element.accessibilityTraits.contains(.adjustable))
        #expect(element.accessibilityLabel == "Start")
        #expect(element.accessibilityValue == "1.5 seconds")
        element.accessibilityIncrement()
        await waitFor { box.ms == 2_000 }
        #expect(box.ms == 2_000)
        await waitFor { find("export.from", in: root)?.accessibilityValue == "2.0 seconds" }
        #expect(find("export.from", in: root)?.accessibilityValue == "2.0 seconds")
        element.accessibilityDecrement()
        element.accessibilityDecrement()
        await waitFor { box.ms == 1_000 }
        #expect(box.ms == 1_000)
    }

    // MARK: Fixture

    private struct Fixture {
        let root: URL
        let library: LocalCaptureLibrary
        let session: SessionID
        let first: SessionPointEvent
        let second: SessionPointEvent

        func remove() { try? FileManager.default.removeItem(at: root) }

        /// Playback settings are not editable in the app yet; write the field the way `settingRallyRolls` does.
        func setSessionRolls(preRollMs: Int, postRollMs: Int) async throws {
            try await rewrite { try $0.settingRallyRolls(preRollMs: preRollMs, postRollMs: postRollMs) }
        }

        func setClipRolls(target: String, preRollMs: Int, postRollMs: Int) async throws {
            try await rewrite { try $0.settingClipRolls(targetId: target, preRollMs: preRollMs, postRollMs: postRollMs) }
        }

        private func rewrite(_ edit: (SessionDocument) throws -> SessionDocument) async throws {
            let document = try edit(try await library.load(session))
            let folder = try await library.recordingFolder(session)
            try CanonicalJSON.encode(document).write(to: folder.appendingPathComponent("session.json"), options: .atomic)
        }
    }

    private static func fixture() async throws -> Fixture {
        let url = try #require(frameCounter(), "render it: python3 scripts/media/render.py --set frameCounter")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = try LocalCaptureLibrary(root: root)
        let setup = FilesImportMatchSetup(playerA: "Player A", playerB: "Player B", format: .bestOfOne,
                                          gameScoring: .noAd, firstServer: .a, nearPlayer: .a, containsFullMatch: true)
        let session = try await library.importMatch(url, setup: setup)
        let first = try await library.appendReviewedPoint(winner: .a, startMs: 600, endMs: 900, for: session)
        let second = try await library.appendReviewedPoint(winner: .b, startMs: 1_500, endMs: 1_800, for: session)
        return Fixture(root: root, library: library, session: session, first: first, second: second)
    }

    // MARK: Frame codes

    /// The committed 640×360 frame-counter fixture at 60 fps, read from the host's git-ignored cache.
    nonisolated static func frameCounter(filePath: String = #filePath) -> URL? {
        var root = URL(fileURLWithPath: filePath).deletingLastPathComponent()
        while root.path != "/" && !FileManager.default.fileExists(atPath: root.appendingPathComponent("spec/fixtures/media").path) {
            root.deleteLastPathComponent()
        }
        guard let data = try? Data(contentsOf: root.appendingPathComponent("spec/fixtures/media/frameCounter/fc-060.truth.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let media = json["media"] as? [String: Any], let path = media["path"] as? String else { return nil }
        let url = root.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Every decoded frame's burned-in code, in presentation order.
    private static func frameCodes(_ url: URL) async throws -> [Int] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        #expect(reader.startReading())
        var codes: [(time: CMTime, code: Int)] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let pixel = CMSampleBufferGetImageBuffer(sample) else { continue }
            codes.append((CMSampleBufferGetPresentationTimeStamp(sample), try burnedFrameCode(pixel)))
        }
        #expect(reader.status == .completed)
        return codes.sorted { CMTimeCompare($0.time, $1.time) < 0 }.map(\.code)
    }

    /// Independent of the exporter: the centres of the 16 top-row 40×40 cells, high bit first.
    private static func burnedFrameCode(_ pixel: CVPixelBuffer) throws -> Int {
        try #require(CVPixelBufferGetWidthOfPlane(pixel, 0) == 640 && CVPixelBufferGetHeightOfPlane(pixel, 0) == 360)
        try #require(CVPixelBufferLockBaseAddress(pixel, .readOnly) == kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pixel, 0)
        let base = try #require(CVPixelBufferGetBaseAddressOfPlane(pixel, 0))
        var code = 0
        for column in 0..<16 {
            let luma = base.load(fromByteOffset: 20 * stride + column * 40 + 20, as: UInt8.self)
            try #require(luma <= 112 || luma >= 144, "a frame-code cell cannot be ambiguous")
            code = (code << 1) | (luma >= 144 ? 1 : 0)
        }
        return code
    }

    // MARK: Accessibility harness

    @MainActor @Observable final class TimeBox {
        var ms: Int
        init(ms: Int) { self.ms = ms }
    }

    struct TimeHarness: View {
        let box: TimeBox
        var body: some View {
            ClipTimeControl(edge: .start, ms: box.ms, canMoveEarlier: box.ms > 0, canMoveLater: true) { delta in
                box.ms = max(0, box.ms + delta)
            }
            .padding()
        }
    }

    /// SwiftUI builds its accessibility tree only when an assistive technology asks for it (as JogStripAccessibilityTests).
    private static let accessibilityEnabled: Bool = {
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(handle, "_AXSApplicationAccessibilitySetEnabled") else { return false }
        typealias SetEnabled = @convention(c) (Bool) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(true)
        return true
    }()

    private func find(_ identifier: String, in root: NSObject, depth: Int = 0) -> NSObject? {
        if (root as? UIAccessibilityIdentification)?.accessibilityIdentifier == identifier { return root }
        if root.responds(to: NSSelectorFromString("accessibilityIdentifier")),
           root.value(forKey: "accessibilityIdentifier") as? String == identifier { return root }
        guard depth < 40 else { return nil }
        var children: [Any] = root.accessibilityElements ?? []
        if children.isEmpty {
            let count = root.accessibilityElementCount()
            if count != NSNotFound, count > 0 { children = (0..<count).compactMap { root.accessibilityElement(at: $0) } }
        }
        if let view = root as? UIView { children += view.subviews }
        for case let child as NSObject in children {
            if let found = find(identifier, in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    private func waitFor(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }
}
