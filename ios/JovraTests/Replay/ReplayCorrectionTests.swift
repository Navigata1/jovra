import AVFoundation
import JovraMedia
import Darwin
import JovraCore
import SwiftUI
import UIKit
import XCTest
@testable import Jovra

/// Replay's correction, routing and extension seams on the demo match and an archive-only session.
@MainActor
final class ReplayCorrectionTests: XCTestCase {
    private let demoID = SessionID(rawValue: "b75c57d3-04df-5b4d-b969-32ed5cbfd97a")
    private var priorKeyWindows: [ObjectIdentifier: UIWindow] = [:]

    private func demoLibrary() async throws -> (URL, LocalCaptureLibrary) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = try LocalCaptureLibrary(root: root)
        try await library.installSampleContent(BundledSampleLibrary.load())
        return (root, library)
    }

    func testFlippingPoint42RefoldsTheOverlayAndEveryLaterPointAndSaysWhichPointsChanged() async throws {
        let (root, library) = try await demoLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = ReviewedPointModel()
        await model.open(library: library, session: demoID)
        let index = try XCTUnwrap(model.index)
        let point42 = try XCTUnwrap(index.points.first { $0.number == 42 })
        let gapBefore43 = try XCTUnwrap(point42.endMs) + 1
        XCTAssertEqual(index.scoreboard(atSessionMs: gapBefore43)?.rows.map(\.points), ["30", "30"])

        await model.correct(pointID: point42.id, winner: .a)

        XCTAssertNil(model.error)
        XCTAssertEqual(model.recalculation, "Score updated for points 42–124")
        let after = try XCTUnwrap(model.index)
        let flipped = try XCTUnwrap(after.points.first { $0.number == 42 })
        XCTAssertEqual(flipped.winner, .a)
        XCTAssertFalse(flipped.needsReview, "choosing the winner is the review")
        XCTAssertNotEqual(flipped.id, point42.id, "the correction is a new event")
        XCTAssertEqual(flipped.originID, point42.id, "it supersedes the original, which stays in the log")
        XCTAssertEqual(after.scoreboard(atSessionMs: gapBefore43)?.rows.map(\.points), ["40", "15"],
                       "Jon won Point 42 from 30–15, so Point 43 starts at 40–15")
        XCTAssertEqual(model.document?.match?.log.count, 125)
        let reopened = ReviewedPointModel()
        await reopened.open(library: try LocalCaptureLibrary(root: root), session: demoID)
        XCTAssertEqual(reopened.index?.points.first { $0.number == 42 }?.winner, .a, "the correction is durable")
    }

    func testRecalculationTextNamesOnePointOrFallsBackToScoreAndStats() throws {
        let content = try BundledSampleLibrary.load()
        let document = try XCTUnwrap(content.library.sessions.first { $0.id == demoID.rawValue })
        let index = ReplayPointIndex(document: document, timeline: try ScoringEngine.fold(ScoringInput(session: document)))
        let id = index.points[123].id
        XCTAssertEqual(ReviewedPointModel.recalculationText([.point(id: id)], index: index), "Score updated for point 124")
        XCTAssertEqual(ReviewedPointModel.recalculationText([.result], index: index), "Score and stats updated")
    }

    func testCalibrationAndStringBrokePresentTheirSheetsForTheSessionAndTime() {
        let router = AppRouter(selectedTab: .sessions)
        let context = ReplayContext(session: demoID, time: ReplayContext.time(sessionMs: 1_103_730),
                                    point: "787834ed-9edc-5024-b62c-b36f790eac7e", isSample: true)
        let presenters = ReplayToolbarPresenters.available(in: context)
        XCTAssertEqual(presenters.map(\.id), ["calibration", "stringBroke", "sessionExport"])
        XCTAssertNil(presenters[0].subtitle)
        XCTAssertNil(presenters[1].subtitle)
        let exportSubtitle = String(localized: "One clip and your match data, saved on this iPhone.", table: "Export")
        XCTAssertEqual(presenters[2].subtitle, exportSubtitle)
        presenters[0].present(context, router: router)
        XCTAssertEqual(router.sheet, .calibration(demoID, MediaTime(value: 1_103_730, timescale: 1_000)))
        presenters[1].present(context, router: router)
        XCTAssertEqual(router.sheet, .stringBroke(demoID, MediaTime(value: 1_103_730, timescale: 1_000)))
    }

    func testSessionExportRemainsAvailableBeforeScoringAndIndependentlyOfTheSelectedPoint() throws {
        for point: PointID? in [nil, "787834ed-9edc-5024-b62c-b36f790eac7e"] {
            let router = AppRouter(selectedTab: .sessions)
            let context = ReplayContext(session: demoID, time: ReplayContext.time(sessionMs: 500),
                                        point: point, isSample: false)
            let export = try XCTUnwrap(ReplayToolbarPresenters.available(in: context).first { $0.id == "sessionExport" })
            export.present(context, router: router)
            XCTAssertEqual(router.sheet, .clipExport(demoID, nil))
        }
    }

    func testExtensionPointsAddNothingUntilTheyAreUsed() {
        let context = ReplayContext(session: demoID, time: ReplayContext.time(sessionMs: 0), point: nil, isSample: true)
        XCTAssertEqual(ReplayTimelineDecorations.all.count, 1, "rally-only skipped time (T33) is the one registered source")
        XCTAssertTrue(ReplayTimelineDecorations.items(for: context, durationMs: 3_240_000).isEmpty,
                      "rally-only playback is off, so the timeline has no decorations")
        XCTAssertTrue(ReplayToolbarPresenters.additional.isEmpty)
        XCTAssertNil(ReplayTransportSlot(context: context).body as? RallyOnlyToggle, "no player, no Rally only disc")
        XCTAssertTrue(ReplayTransportSlotDetail(context: context).body is RallyOnlyCard,
                      "the rally-only card shows itself only when it has something to say")
        XCTAssertTrue(ReplayVideoOverlay(context: context).body is EmptyView)
        struct GapChips: ReplayTimelineDecoration {
            func items(for context: ReplayContext, durationMs: Int) -> [ReplayTimelineDecorationItem] {
                [.init(id: "gap", kind: .chip("+0:42"), startMs: 1_000, endMs: 1_000)]
            }
        }
        XCTAssertEqual(ReplayTimelineDecorations.items(for: context, durationMs: 10_000, from: [GapChips()]).map(\.id), ["gap"],
                       "a registered decoration reaches the timeline")
    }

    /// Archive-only: the video surface is the missing-video StateCard while the points timeline and point card work.
    func testArchiveOnlySessionShowsMissingVideoWhileTheTimelineAndPointCardWork() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SessionStore(root: root)
        let id = SessionID(rawValue: UUID().uuidString)
        try await store.create(ReplayFixtures.archiveOnlySession(id: id))
        _ = try await store.appendReviewedPoint(winner: .a, startMs: 1_000, endMs: 9_000, for: id.rawValue)
        _ = try await store.appendReviewedPoint(winner: .b, startMs: 12_000, endMs: 20_000, for: id.rawValue)
        let library = try LocalCaptureLibrary(root: root)
        let window = try mount(ReplayRequest(session: id, point: nil, filter: nil), library: library)
        defer { unmount(window) }
        let view = try XCTUnwrap(window.rootViewController?.view)
        let state = await waitFor("video.state", in: view)
        XCTAssertNotNil(state, "the shared missing-video StateCard")
        let correction = await waitFor("replay.outcome.B", in: view)
        XCTAssertNotNil(correction, "the point card's correction stays available")
        let timeline = await waitFor("replay.timeline", in: view)
        XCTAssertEqual(timeline?.accessibilityValue, "Point 1, 0–0, 0–0, Jon serving, Jon won")
        if let timeline {
            let connected = (timeline as? UIView)?.window === window
            rotorStage("archive-adjustable-\(NSStringFromClass(type(of: timeline)))-connected-\(connected)")
            XCTAssertTrue(timeline.accessibilityTraits.contains(.adjustable))
        }
        timeline?.accessibilityIncrement()
        let moved = await waitForValue(of: "replay.timeline", in: view, prefix: "Point 2,")
        XCTAssertEqual(moved, "Point 2, 0–0, 15–0, Jon serving, Alex won", "VoiceOver's swipe up moves one point")
        find("replay.timeline", in: view)?.accessibilityDecrement()
        let back = await waitForValue(of: "replay.timeline", in: view, prefix: "Point 1,")
        XCTAssertNotNil(back, "swipe down moves back one point")
        XCTAssertNil(find("transport", in: view), "no transport without a video")
    }

    /// Actual ReplayScreen/VideoSurface/ScoreboardOverlay wiring, not just a ScoreboardState label oracle.
    /// Point times are deliberately compressed synthetic metadata; this does not measure tennis or normal navigation.
    func testCompletedTailRendersTheFinalResultThroughTheLiveReplayScreenAndAccessibility() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let clock = VirtualCaptureClock()
        let camera = FixtureCamera(url: source, duration: CMTime(value: 2, timescale: 1), clock: clock)
        let capture = NativeCaptureCoordinator(library: library, source: camera, clock: clock)
        try await capture.prepare(seed: ReplayFixtures.seed(), preset: .init(width: 1280, height: 720), microphone: .denied)
        try await capture.start(); try await camera.waitUntilFinished(); try await capture.stop()
        let id = try XCTUnwrap(capture.sessionID)
        let recording = try XCTUnwrap(capture.savedRecording)
        let original = try await library.fileURL(id, relativePath: try XCTUnwrap(recording.segments.first).file.path)
        let originalBytes = try Data(contentsOf: original)
        // Twenty-four A winners complete the same best-of-one set as the independent public fold tests.
        for offset in 0..<24 {
            _ = try await library.appendReviewedPoint(winner: .a, startMs: offset * 10,
                                                       endMs: offset * 10 + 5, for: id)
        }
        let savedBeforePresentation = try await library.load(id)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        XCTAssertEqual(scenes.count, 1, "the test requires one actual foreground host scene")
        let scene = try XCTUnwrap(scenes.count == 1 ? scenes.first : nil)
        let window = try mount(ReplayRequest(session: id, point: nil, filter: nil), library: library, scene: scene)
        defer { unmount(window) }
        let view = try XCTUnwrap(window.rootViewController?.view)
        let appeared = await waitFor("replay.scoreboard", in: view)
        let initial = try XCTUnwrap(appeared)
        XCTAssertEqual(initial.accessibilityLabel, "Jon 0 games, 0. Alex 0 games, 0. Jon serving")
        // The actual adjustable jog drives the mounted screen's player and private playhead lookup.
        for frame in 1...10 {
            let jog = try XCTUnwrap(find("playback.jog", in: view))
            XCTAssertTrue(jog.accessibilityTraits.contains(.adjustable))
            jog.accessibilityIncrement()
            let landed = await waitForValue(of: "playback.readout", in: view, prefix: "f \(frame) ·")
            XCTAssertNotNil(landed, "the native frame readout acknowledges every real one-frame adjustment")
        }
        var finalLabel: String?
        for _ in 0..<300 {
            finalLabel = find("replay.scoreboard", in: view)?.accessibilityLabel
            if finalLabel == "Final result. Jon, Alex. Jon won. 6-0" { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(finalLabel, "Final result. Jon, Alex. Jon won. 6-0")
        XCTAssertFalse(finalLabel?.contains("serving") ?? true)
        let board = try XCTUnwrap(find("replay.scoreboard", in: view))
        XCTAssertFalse(board.accessibilityFrame.isEmpty)
        XCTAssertTrue(window.convert(window.bounds, to: nil).contains(board.accessibilityFrame),
                      "the terminal overlay's native AX frame must be inside the owned presentation")
        var didRender = false
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            didRender = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(didRender, "the attachment must contain the actual hosted native hierarchy")
        let attachment = XCTAttachment(image: image)
        attachment.name = "replay-terminal-score-hosted-native"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(try Data(contentsOf: original), originalBytes)
        let persisted = try await library.load(id)
        XCTAssertEqual(persisted.match?.log.count, 24)
        XCTAssertEqual(persisted.match?.log, savedBeforePresentation.match?.log,
                       "presentation and accessibility must not rewrite any saved event")
    }

    /// #30: an empty stroke filter explains itself without limiting the whole recording clock.
    func testForehandsWithoutTagsShowsItsExplanationAndStillScrubsTheWholeVideo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let clock = VirtualCaptureClock()
        let camera = FixtureCamera(url: source, duration: CMTime(value: 2, timescale: 1), clock: clock)
        let capture = NativeCaptureCoordinator(library: library, source: camera, clock: clock)
        try await capture.prepare(seed: ReplayFixtures.seed(), preset: .init(width: 1280, height: 720), microphone: .denied)
        try await capture.start(); try await camera.waitUntilFinished(); try await capture.stop()
        let id = try XCTUnwrap(capture.sessionID)
        for (start, end, winner) in [(100, 200, Side.a), (400, 500, .b)] {
            _ = try await library.appendReviewedPoint(winner: winner, startMs: start, endMs: end, for: id)
        }
        let saved = try await library.load(id)
        XCTAssertTrue(saved.shots?.isEmpty ?? true, "the real saved fixture has no manual stroke tags")
        let original = try await library.fileURL(id, relativePath: try XCTUnwrap(saved.recording.segments.first).file.path)
        let originalBytes = try Data(contentsOf: original)
        let window = try mount(ReplayRequest(session: id, point: nil, filter: nil), library: library)
        defer { unmount(window) }
        let view = try XCTUnwrap(window.rootViewController?.view)
        let appeared = await waitFor("replay.filter.forehands", in: view)
        let filter = try XCTUnwrap(appeared)
        XCTAssertTrue(filter.accessibilityTraits.contains(.button))
        XCTAssertTrue(filter.accessibilityActivate(), "activate the actual native Forehands filter")
        let empty = await waitFor("replay.filter.empty", in: view)
        let spokenEmpty = try XCTUnwrap(empty).accessibilityLabel ?? ""
        XCTAssertTrue(spokenEmpty.contains("No tagged forehands yet"))
        XCTAssertTrue(spokenEmpty.contains("Tag strokes in Point details. The whole video can still be scrubbed."))
        for (direction, frame) in [(1, 30), (1, 59), (-1, 29), (-1, 0)] {
            let track = try XCTUnwrap(find("replay.timeline", in: view))
            if direction > 0 { track.accessibilityIncrement() } else { track.accessibilityDecrement() }
            let landed = await waitForValue(of: "playback.readout", in: view, prefix: "f \(frame) ·")
            XCTAssertNotNil(landed, "the empty-filter timeline reaches the recording middle, last frame and start")
            XCTAssertNotNil(find("replay.filter.empty", in: view), "scrubbing does not silently clear the filter")
        }
        let after = try await library.load(id)
        XCTAssertEqual(after.match?.log, saved.match?.log)
        XCTAssertEqual(after.shots, saved.shots)
        XCTAssertEqual(try Data(contentsOf: original), originalBytes)
    }

    func testActualEstimatedPointCandidateShowsBothBadgesWithoutChangingItsStoredDecision() async throws {
        let (root, id) = try await ReplayEstimatedFixture.make()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let saved = try await library.load(id)
        let window = try mount(ReplayRequest(session: id, point: nil, filter: nil), library: library)
        defer { unmount(window) }
        let view = try XCTUnwrap(window.rootViewController?.view)
        let shownEstimated = await waitFor("replay.point.estimated", in: view)
        let shownReview = await waitFor("replay.point.needsReview", in: view)
        XCTAssertEqual(try XCTUnwrap(shownEstimated).accessibilityLabel, "Estimated value")
        XCTAssertEqual(try XCTUnwrap(shownReview).accessibilityLabel, "Needs review")
        XCTAssertEqual(find("replay.outcome.B", in: view)?.accessibilityValue, "Suggested")
        XCTAssertFalse(find("replay.outcome.B", in: view)?.accessibilityTraits.contains(.selected) ?? true,
                       "an estimated suggestion is not shown as the player's confirmed decision")
        let after = try await library.load(id)
        XCTAssertEqual(after.match?.log, saved.match?.log)
        guard case .point(let point)? = after.match?.log.first else { return XCTFail("retained real suggestion") }
        XCTAssertNil(point.reviewed)
        XCTAssertEqual(point.detected?.provenance, .estimated)
        XCTAssertEqual(point.reviewState, .needsReview)
    }

    /// Public UIKit rotor delivery on the coherent demo log, with video explicitly unavailable.
    /// This exercises native rotor entry callbacks; it is not a VoiceOver speech/gesture test.
    func testNativePointsRotorTraversesAll124CoherentFixtureEntries() async throws {
        rotorStage("entry")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        rotorStage("before-bundle-load")
        let content = try BundledSampleLibrary.load()
        rotorStage("bundle-loaded")
        var document = try XCTUnwrap(content.library.sessions.first { $0.id == demoID.rawValue })
        rotorStage("document-selected")
        let id = SessionID(rawValue: UUID().uuidString)
        let archive = ReplayFixtures.archiveOnlySession(id: id)
        document.id = id.rawValue // Not a bundled-media id: the rotor fixture never opens the demo video.
        document.recording.mediaAvailable = false
        document.storage = archive.storage; document.original = archive.original; document.archive = archive.archive
        let store = try SessionStore(root: root)
        try await store.create(document)
        rotorStage("document-stored")
        let library = try LocalCaptureLibrary(root: root)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        XCTAssertEqual(scenes.count, 1)
        let scene = try XCTUnwrap(scenes.count == 1 ? scenes.first : nil)
        let window = try mount(ReplayRequest(session: id, point: nil, filter: nil), library: library, scene: scene)
        rotorStage("mounted-in-foreground")
        defer {
            rotorStage("hide-begin")
            unmount(window)
            rotorStage("hide-complete")
        }
        let view = try XCTUnwrap(window.rootViewController?.view)
        let state = await waitFor("video.state", in: view)
        XCTAssertNotNil(state, "archive metadata prevents any original-video dependency")
        rotorStage("missing-state-observed")
        let cycle = UIView()
        cycle.accessibilityElements = [cycle, cycle]
        let cycleResult = try findRotor("Not a registered rotor", in: cycle)
        XCTAssertNil(cycleResult, "repeated/cyclic nodes terminate")
        cycle.accessibilityElements = nil
        rotorStage("cycle-control-passed")
        var exposed: UIAccessibilityCustomRotor?
        for _ in 0..<300 {
            rotorStage("query-rotor")
            exposed = try findRotor("Points", in: view)
            if exposed != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let rotor = try XCTUnwrap(exposed, "the actual mounted SwiftUI Points rotor must be exposed")
        rotorStage("rotor-found")
        let timeline = try XCTUnwrap(find("replay.timeline", in: view))
        XCTAssertEqual(timeline.accessibilityValue, "Point 1, 0–0, 0–0, Jon serving, 2 shots, Jon won")
        UIAccessibility.post(notification: .layoutChanged, argument: timeline)
        // UIKit's currentItem names the actual current target. Do not invent an unmounted first entry.
        var current = UIAccessibilityCustomRotorItemResult(targetElement: timeline, targetRange: nil)
        var focusedTarget: NSObject? = timeline
        let steps: [(UIAccessibilityCustomRotor.Direction, Int)] = [(.next, 2), (.previous, 1)]
            + (2...124).map { (UIAccessibilityCustomRotor.Direction.next, $0) }
        var visited: Set<String> = []
        var identities: [Int: ObjectIdentifier] = [:]
        for (direction, number) in steps {
            rotorStage("search-\(number)-begin")
            let predicate = UIAccessibilityCustomRotorSearchPredicate()
            predicate.currentItem = current
            predicate.searchDirection = direction
            let found = withExtendedLifetime(focusedTarget) { rotor.itemSearchBlock(predicate) }
            rotorStage("search-\(number)-returned")
            let result = try XCTUnwrap(found, "the rotor must deliver entry \(number)")
            focusedTarget = try XCTUnwrap(result.targetElement as? NSObject)
            guard let value = await waitForValue(of: "replay.timeline", in: view, prefix: "Point \(number),") else {
                XCTFail("rotor entry \(number) did not select/announce that point on the actual timeline"); return
            }
            rotorStage("readback-\(number)")
            let target = try XCTUnwrap(focusedTarget)
            let identifier = (target as? UIAccessibilityIdentification)?.accessibilityIdentifier ?? ""
            XCTAssertTrue(identifier.hasPrefix("replay.rotor.point."), "a real marker has its own target, not the shared timeline")
            XCTAssertEqual(target.accessibilityLabel, value)
            XCTAssertFalse(target.accessibilityFrame.isEmpty)
            XCTAssertTrue(window.convert(window.bounds, to: nil).contains(target.accessibilityFrame))
            if let previous = identities[number] { XCTAssertEqual(ObjectIdentifier(target), previous) }
            identities[number] = ObjectIdentifier(target)
            guard await waitForPointTitle(number, in: view) else {
                XCTFail("the actual visible PointCard did not follow rotor entry \(number)"); return
            }
            visited.insert(value) // Point 2 is intentionally revisited after proving the reverse move to Point 1.
            if number == 42 {
                XCTAssertEqual(value, "Point 42, 4–3, 30–15, Alex serving, 8 shots, Alex won, needs review")
            }
            current = result
        }
        XCTAssertEqual(visited.count, 124)
        XCTAssertEqual(Set(identities.values).count, 124, "124 genuine point targets, not 124 labels for one node")
        window.isHidden = true
        XCTAssertFalse(try XCTUnwrap(focusedTarget).accessibilityActivate(), "a closed presentation refuses stale target activation")
        let staleQuery = UIAccessibilityCustomRotorSearchPredicate()
        staleQuery.currentItem = current; staleQuery.searchDirection = .previous
        XCTAssertNil(rotor.itemSearchBlock(staleQuery), "a hidden/closed timeline refuses stale navigation")
        let after = try await library.load(id)
        XCTAssertEqual(after.match?.log, document.match?.log)
        XCTAssertEqual(after.shots, document.shots)
        rotorStage("complete")
    }

    private func waitForPointTitle(_ number: Int, in view: NSObject) async -> Bool {
        for _ in 0..<300 {
            let title = find("replay.point.title", in: view)?.accessibilityLabel ?? ""
            if title == "Point \(number)" || title.hasPrefix("Point \(number) ·") { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    private func rotorStage(_ value: String) {
        FileHandle.standardError.write(Data(("REPLAY_ROTOR_STAGE: " + value + "\n").utf8))
    }

    private enum RotorTraversalError: Error { case budget(String) }

    private func findRotor(_ name: String, in root: NSObject) throws -> UIAccessibilityCustomRotor? {
        var pending: [NSObject] = [root]
        var queued: Set<ObjectIdentifier> = [ObjectIdentifier(root)]
        var visited: Set<ObjectIdentifier> = []
        var cursor = 0
        while cursor < pending.count {
            let node = pending[cursor]; cursor += 1
            guard visited.insert(ObjectIdentifier(node)).inserted else { continue }
            guard visited.count <= 4_096 else { throw RotorTraversalError.budget("AX nodes") }
            rotorStage("node-\(visited.count)-\(NSStringFromClass(type(of: node)))-get-rotors")
            let rotors = node.accessibilityCustomRotors ?? [] // Never invoke a framework-owned provider block directly.
            guard rotors.count <= 4_096 else { throw RotorTraversalError.budget("rotor provider array") }
            rotorStage("node-\(visited.count)-rotors-returned-\(rotors.count)")
            if let rotor = rotors.first(where: { $0.name == name }) { return rotor }
            var children: [Any] = node.accessibilityElements ?? []
            guard children.count <= 4_096 else { throw RotorTraversalError.budget("AX provider array") }
            if children.isEmpty {
                let count = node.accessibilityElementCount()
                guard count == NSNotFound || (0...4_096).contains(count) else { throw RotorTraversalError.budget("AX child count") }
                if count != NSNotFound, count > 0 { children = (0..<count).compactMap { node.accessibilityElement(at: $0) } }
            }
            if let view = node as? UIView {
                let subviews = view.subviews
                guard subviews.count <= 4_096, children.count + subviews.count <= 4_096 else {
                    throw RotorTraversalError.budget("AX plus view children")
                }
                children += subviews
            }
            for case let child as NSObject in children {
                let identity = ObjectIdentifier(child)
                guard !queued.contains(identity) else { continue }
                guard pending.count < 8_192 else { throw RotorTraversalError.budget("AX pending queue") }
                queued.insert(identity); pending.append(child)
            }
        }
        return nil
    }

    private func mount(_ request: ReplayRequest, library: LocalCaptureLibrary, scene: UIWindowScene? = nil) throws -> UIWindow {
        let handle = try XCTUnwrap(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW))
        defer { dlclose(handle) }
        let symbol = try XCTUnwrap(dlsym(handle, "_AXSApplicationAccessibilitySetEnabled"))
        typealias SetEnabled = @convention(c) (Bool) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(true)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        let foreground = try XCTUnwrap(scenes.count == 1 ? scenes.first : nil, "one actual foreground host scene")
        let requested = scene ?? foreground
        let confirmed = try XCTUnwrap(requested === foreground ? requested : nil, "the requested scene is the active host")
        let window = UIWindow(windowScene: confirmed)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        if let previous = confirmed.windows.first(where: \.isKeyWindow) {
            priorKeyWindows[ObjectIdentifier(window)] = previous
        }
        window.rootViewController = UIHostingController(rootView: ReplayScreen(request: request)
            .environment(AppRouter(selectedTab: .sessions))
            .environment(\.localCaptureLibrary, .ready(library)))
        window.makeKeyAndVisible()
        return window
    }

    private func unmount(_ window: UIWindow) {
        window.isHidden = true
        if let previous = priorKeyWindows.removeValue(forKey: ObjectIdentifier(window)),
           previous.windowScene === window.windowScene { previous.makeKey() }
    }

    private func waitForValue(of identifier: String, in root: NSObject, prefix: String) async -> String? {
        for _ in 0..<300 {
            if let value = find(identifier, in: root)?.accessibilityValue, value.hasPrefix(prefix) { return value }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }

    private func waitFor(_ identifier: String, in root: NSObject) async -> NSObject? {
        for _ in 0..<300 {
            if let result = find(identifier, in: root) { return result }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }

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
}
