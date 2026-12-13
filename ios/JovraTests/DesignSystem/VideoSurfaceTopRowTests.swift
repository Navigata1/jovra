import AVFoundation
import SwiftUI
import UIKit
import XCTest
@testable import Jovra

/// The real video surface must not break “Sample” to keep a scoreboard beside it.
@MainActor
final class VideoSurfaceTopRowTests: XCTestCase {
    func testLargeTypeKeepsScoreAndWholeSampleAboveTheSameSyntheticVideo() async throws {
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let original = try Data(contentsOf: fixture)
        let frames = Frames()
        let player = AVPlayer(url: fixture)
        let size = DynamicTypeSize.accessibility5
        let natural = UIHostingController(rootView: SampleBadge(size: .small, onForest: true)
            .fixedSize().environment(\.dynamicTypeSize, size))
            .sizeThatFits(in: CGSize(width: 342, height: CGFloat.greatestFiniteMagnitude))
        XCTAssertLessThanOrEqual(natural.width, 342, "The complete word fits alone at its full text size")
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        XCTAssertEqual(scenes.count, 1, "Require one actual foreground host scene")
        let scene = try XCTUnwrap(scenes.count == 1 ? scenes.first : nil)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: SurfaceFixture(player: player, frames: frames)
            .frame(width: 342).environment(\.dynamicTypeSize, size)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        window.makeKeyAndVisible()
        defer { player.pause(); window.isHidden = true; window.rootViewController = nil; previous?.makeKey() }
        let laidOut = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !frames.score.isEmpty && !frames.sample.isEmpty && !frames.surface.isEmpty
        }, object: nil)
        await fulfillment(of: [laidOut], timeout: 5)
        let layers = videoLayers(in: window.layer).filter { $0.player === player }
        XCTAssertEqual(layers.count, 1, "Observe this fixture's actual native picture layer")
        let layer = try XCTUnwrap(layers.first)
        let pictureReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in layer.isReadyForDisplay }, object: nil)
        await fulfillment(of: [pictureReady], timeout: 5)
        XCTAssertTrue(layer.isReadyForDisplay, "Before/after captures must show the loaded synthetic recording")
        print("VIDEO_TOP_ROW", "score", frames.score, "sample", frames.sample, "single-line", natural)
        XCTAssertGreaterThanOrEqual(frames.sample.width + 0.5, natural.width,
                                    "Sample must keep its whole-word width instead of wrapping Sam-ple")
        XCTAssertLessThanOrEqual(frames.sample.height, natural.height + 0.5,
                                 "The word Sample stays on one line at the requested font size")
        XCTAssertGreaterThanOrEqual(frames.sample.minY, frames.score.maxY + 7.5,
                                    "When they cannot fit side by side, both labels get separate full-width rows")
        XCTAssertTrue(frames.surface.contains(frames.score))
        XCTAssertTrue(frames.surface.contains(frames.sample))
        XCTAssertEqual(try Data(contentsOf: fixture), original, "Presentation never changes the recording")
        var didRender = false
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            didRender = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(didRender, "The retained picture must be a successful native window render")
        let attachment = XCTAttachment(image: image)
        attachment.name = "video-top-row-ax5-same-synthetic-recording"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testFittingAccessibilityLabelsStayOnOneRowAtFullSize() async throws {
        try await assertHorizontalRow(width: 466, size: .accessibility5, compactSample: true)
    }

    /// A 900-point component proposal, not a claim of iPad/device viewport visibility.
    func testWideReplayCaptionChoicesKeepAHorizontalRowWhenTheyFit() async throws {
        try await assertHorizontalRow(width: 900, size: .accessibility5, compactSample: false)
    }

    func testTurnRotatesTheNativeLayerClockwiseWithoutTurningTheScore() async throws {
        try await assertHorizontalRow(width: 342, size: .large, compactSample: false, turn: 90)
    }

    func testNormalTextKeepsTheOverlayAndVideoAspectRatio() async throws {
        try await assertHorizontalRow(width: 342, size: .large, compactSample: false)
    }

    private func assertHorizontalRow(width: CGFloat, size: DynamicTypeSize, compactSample: Bool, turn: Int = 0) async throws {
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let player = AVPlayer(url: fixture)
        let frames = Frames()
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        XCTAssertEqual(scenes.count, 1)
        let scene = try XCTUnwrap(scenes.count == 1 ? scenes.first : nil)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView:
            SurfaceFixture(player: player, frames: frames, compactSample: compactSample, turn: turn)
                .frame(width: width).environment(\.dynamicTypeSize, size)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        window.makeKeyAndVisible()
        defer { player.pause(); window.isHidden = true; window.rootViewController = nil; previous?.makeKey() }
        let laidOut = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !frames.score.isEmpty && !frames.sample.isEmpty && !frames.surface.isEmpty
        }, object: nil)
        await fulfillment(of: [laidOut], timeout: 5)
        let natural = UIHostingController(rootView: SampleBadge(size: .small, onForest: true)
            .fixedSize().environment(\.dynamicTypeSize, size))
            .sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        XCTAssertEqual(frames.score.minY, frames.sample.minY, accuracy: 0.5,
                       "Labels which fit retain their horizontal row")
        XCTAssertGreaterThanOrEqual(frames.sample.width + 0.5, natural.width)
        XCTAssertLessThanOrEqual(frames.sample.height, natural.height + 0.5)
        XCTAssertTrue(frames.surface.contains(frames.score))
        XCTAssertTrue(frames.surface.contains(frames.sample))
        if size == .large {
            XCTAssertEqual(frames.surface.height, width * 9 / 16, accuracy: 0.5,
                           "Normal text stays over the original 16:9 picture")
        }
        if turn == 90 {
            let layer = try XCTUnwrap(videoLayers(in: window.layer).first { $0.player === player })
            XCTAssertEqual(layer.videoGravity, .resizeAspect)
            XCTAssertEqual(layer.bounds.height, width, accuracy: 1)
            XCTAssertEqual(layer.bounds.width, frames.surface.height, accuracy: 1)
            let origin = layer.convert(CGPoint.zero, to: window.layer)
            let right = layer.convert(CGPoint(x: layer.bounds.maxX, y: 0), to: window.layer)
            XCTAssertEqual(origin.x, right.x, accuracy: 1)
            XCTAssertEqual(right.y - origin.y, frames.surface.height, accuracy: 1)
            XCTAssertGreaterThan(frames.score.width, frames.score.height)
            XCTAssertLessThan(frames.score.maxX, frames.sample.minX)
        }
        print("VIDEO_FITTING_ROW", size, "score", frames.score, "sample", frames.sample)
    }

    private func videoLayers(in layer: CALayer) -> [AVPlayerLayer] {
        (layer as? AVPlayerLayer).map { [$0] } ?? (layer.sublayers ?? []).flatMap { videoLayers(in: $0) }
    }
}

@MainActor private final class Frames {
    var score = CGRect.zero
    var sample = CGRect.zero
    var surface = CGRect.zero
}

private struct SurfaceFixture: View {
    let player: AVPlayer
    let frames: Frames
    var compactSample = false
    var turn = 0
    private let board = ScoreboardState(rows: [
        .init(side: .a, name: "Jon", games: 0, points: "0", isServing: true),
        .init(side: .b, name: "Alex", games: 0, points: "15", isServing: false)
    ])
    var body: some View {
        VideoSurface(content: .player(player, still: nil), zoom: .constant(VideoZoom()), clockwiseDegrees: turn) {
            ScoreboardOverlay(state: board)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.score = $0 }
        } topTrailing: {
            // The actual Replay client first offers the full caption, then its compact Sample badge.
            Group {
                if compactSample {
                    SampleBadge(size: .small, onForest: true)
                } else {
                    ViewThatFits(in: .horizontal) {
                        SampleBadge.video.fixedSize(horizontal: true, vertical: false)
                        SampleBadge(size: .small, onForest: true)
                    }
                }
            }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.sample = $0 }
        } bottomBar: { EmptyView() }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.surface = $0 }
    }
}
