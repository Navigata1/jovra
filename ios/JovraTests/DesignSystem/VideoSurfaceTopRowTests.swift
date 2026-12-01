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
        let attachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        })
        attachment.name = "video-top-row-ax5-same-synthetic-recording"
        attachment.lifetime = .keepAlways
        add(attachment)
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
    private let board = ScoreboardState(rows: [
        .init(side: .a, name: "Jon", games: 0, points: "0", isServing: true),
        .init(side: .b, name: "Alex", games: 0, points: "15", isServing: false)
    ])
    var body: some View {
        VideoSurface(content: .player(player, still: nil), zoom: .constant(VideoZoom())) {
            ScoreboardOverlay(state: board)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.score = $0 }
        } topTrailing: {
            // The actual Replay client first offers the full caption, then its compact Sample badge.
            ViewThatFits(in: .horizontal) {
                SampleBadge.video.fixedSize(horizontal: true, vertical: false)
                SampleBadge(size: .small, onForest: true)
            }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.sample = $0 }
        } bottomBar: { EmptyView() }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.surface = $0 }
    }
}
