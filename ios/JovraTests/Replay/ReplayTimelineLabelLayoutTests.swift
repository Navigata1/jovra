import JovraCore
import SwiftUI
import UIKit
import XCTest
@testable import Jovra

/// Measures real timeline text against its allocated row and the following Replay readout.
/// A successful measurement does not attribute the separate anonymous accessibility-audit failure.
@MainActor
final class ReplayTimelineLabelLayoutTests: XCTestCase {
    func testLargeEndpointLabelsFitTheirRow() async throws { try await measure(.large, name: "large") }
    func testXXXLargeEndpointLabelsFitTheirRow() async throws { try await measure(.xxxLarge, name: "xxxLarge") }
    func testAX5EndpointLabelsFitTheirRow() async throws { try await measure(.accessibility5, name: "AX5") }

    private func measure(_ size: DynamicTypeSize, name: String) async throws {
        let handle = try XCTUnwrap(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW))
        defer { dlclose(handle) }
        let symbol = try XCTUnwrap(dlsym(handle, "_AXSApplicationAccessibilitySetEnabled"))
        typealias Enable = @convention(c) (Bool) -> Void
        unsafeBitCast(symbol, to: Enable.self)(true) // Existing hosted-test convention; never app code.
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        let scene = try XCTUnwrap(scenes.count == 1 ? scenes.first : nil, "One actual foreground host scene")
        let previous = scene.windows.first(where: \.isKeyWindow)
        let frames = TimelineFrames()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView:
            TimelineFixture(frames: frames).frame(width: 342)
                .environment(\.dynamicTypeSize, size).environment(\.locale, Locale(identifier: "en_US"))
                .padding(.top, 80)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.white).preferredColorScheme(.light))
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKey() }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !frames.timeline.isEmpty && !frames.readout.isEmpty
        }, object: nil)
        await fulfillment(of: [ready], timeout: 5)
        defer { retainRender(window, name: name) }
        let nodes = try accessibilityNodes(window)
        print("TIMELINE_LAYOUT_NODES", name, nodes.map {
            "\(NSStringFromClass(type(of: $0))) id=\(identifier($0) ?? "nil") label=\($0.accessibilityLabel ?? "nil")"
        })
        let marker = try XCTUnwrap(nodes.first { identifier($0) == "replay.timeline" })
        let readout = try XCTUnwrap(nodes.first { identifier($0) == "replay.time" })
        @MainActor func clockLabel(_ node: NSObject) -> String {
            (node.accessibilityLabel ?? "").filter { !$0.isWhitespace }
        }
        let ticks = nodes.filter { ["0:00", "0:07", "0:00,0:07"].contains(clockLabel($0)) }
        let labels = ticks.map(clockLabel)
        let endpoints = Set(labels.flatMap { $0.split(separator: ",").map(String.init) })
        XCTAssertEqual(endpoints, Set(["0:00", "0:07"]), "Both actual endpoint labels must be measured")
        for label in Set(labels) {
            XCTAssertEqual(labels.filter { $0 == label }.count, 1, "Endpoint text rows must be unambiguous")
        }
        let timeline = window.convert(frames.timeline, to: nil)
        let markerRect = marker.accessibilityFrame
        let regionTop = markerRect.maxY + 4 // The actual marker row is followed by the declared 4pt gap.
        let region = CGRect(x: timeline.minX, y: regionTop, width: timeline.width,
                            height: timeline.maxY - regionTop)
        let reference = UIHostingController(rootView: Text("0:00").font(.jovraCaption.monospacedDigit())
            .fixedSize().environment(\.dynamicTypeSize, size))
            .sizeThatFits(in: CGSize(width: 342, height: CGFloat.greatestFiniteMagnitude))
        XCTAssertEqual(timeline.width, 342, accuracy: 0.5)
        XCTAssertGreaterThan(region.height, 0)
        XCTAssertTrue(window.convert(window.bounds, to: nil).contains(timeline))
        var records: [[String: Any]] = []
        for tick in ticks {
            let rect = tick.accessibilityFrame
            records.append(["label": tick.accessibilityLabel ?? "", "rect": numbers(rect)])
            XCTAssertGreaterThanOrEqual(rect.height + 0.5, reference.height, "The measured line retains its full natural font height")
            XCTAssertTrue(region.insetBy(dx: -0.5, dy: -0.5).contains(rect),
                          "Endpoint text must fit its allocated row: \(rect) versus \(region)")
            XCTAssertLessThanOrEqual(rect.maxY, readout.accessibilityFrame.minY + 0.5,
                                     "Endpoint glyphs must not overlap the adjacent actual time readout")
        }
        let report: [String: Any] = ["size": name, "timeline": numbers(timeline), "marker": numbers(markerRect),
            "labelRegion": numbers(region), "actualReadout": numbers(readout.accessibilityFrame),
            "naturalEndpoint": [reference.width, reference.height], "actualTickText": records]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        print("TIMELINE_LABEL_MEASUREMENT", String(decoding: data, as: UTF8.self))
        let measurement = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        measurement.name = "timeline-label-measurement-\(name)"; measurement.lifetime = .keepAlways; add(measurement)
    }

    private func retainRender(_ window: UIWindow, name: String) {
        var rendered = false
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            rendered = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(rendered, "The actual timeline text must be inspectable in the native render")
        let picture = XCTAttachment(image: image)
        picture.name = "timeline-label-native-render-\(name)"; picture.lifetime = .keepAlways; add(picture)
    }

    private func identifier(_ node: NSObject) -> String? {
        if let value = (node as? UIAccessibilityIdentification)?.accessibilityIdentifier { return value }
        if node.responds(to: NSSelectorFromString("accessibilityIdentifier")) {
            return node.value(forKey: "accessibilityIdentifier") as? String
        }
        return nil
    }

    private func numbers(_ rect: CGRect) -> [CGFloat] { [rect.minX, rect.minY, rect.width, rect.height] }

    private enum TraversalError: Error { case budget }
    private func accessibilityNodes(_ root: NSObject) throws -> [NSObject] {
        var pending = [root], nodes: [NSObject] = [], cursor = 0
        var seen: Set<ObjectIdentifier> = [ObjectIdentifier(root)]
        while cursor < pending.count {
            let node = pending[cursor]; cursor += 1; nodes.append(node)
            var children: [Any] = node.accessibilityElements ?? []
            guard children.count <= 4_096 else { throw TraversalError.budget }
            if children.isEmpty {
                let count = node.accessibilityElementCount()
                guard count == NSNotFound || (0...4_096).contains(count) else { throw TraversalError.budget }
                if count != NSNotFound, count > 0 { children = (0..<count).compactMap { node.accessibilityElement(at: $0) } }
            }
            if let view = node as? UIView {
                guard view.subviews.count <= 4_096, children.count + view.subviews.count <= 4_096 else { throw TraversalError.budget }
                children += view.subviews
            }
            for case let child as NSObject in children {
                if seen.insert(ObjectIdentifier(child)).inserted {
                    guard pending.count < 4_096 else { throw TraversalError.budget }
                    pending.append(child)
                }
            }
        }
        return nodes
    }
}

@MainActor private final class TimelineFrames {
    var timeline = CGRect.zero
    var readout = CGRect.zero
}

private struct TimelineFixture: View {
    let frames: TimelineFrames
    private let points = (1...4).map { number in
        ReplayPoint(id: "layout-point-\(number)", originID: "layout-point-\(number)", number: number,
                    setNumber: 1, gameNumber: 1, isTiebreak: false, serverName: "Jon", serverSide: .a,
                    games: SideCounts(A: 0, B: 0), calls: ("0", "0"), shots: nil, winner: nil,
                    winnerName: nil, provenance: .manual, needsReview: false, isBreakPoint: false,
                    endType: .unknown, serveNumber: nil, startMs: (number - 1) * 1_500, endMs: (number - 1) * 1_500 + 1_000)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EventTimeline(points: points, marks: [], current: points[1], playheadMs: 500, durationMs: 7_000,
                          onScrub: { _ in }, onScrubEnded: { _ in }, onSelectPoint: { _ in })
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.timeline = $0 }
            HStack {
                ReplayTimeReadout(playheadMs: 500, durationMs: 7_000)
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.readout = $0 }
        }
    }
}
