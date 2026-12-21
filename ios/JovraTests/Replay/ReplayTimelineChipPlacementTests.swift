import XCTest
@testable import Jovra

/// The timeline's chip row (an extension point for T33's skipped-time chips): chips with an action are placed
/// over their stretch in priority order, and a chip that would overlap one placed before it is left out.
final class ReplayTimelineChipPlacementTests: XCTestCase {
    func testChipsThatWouldOverlapGiveWayToHigherPriority() {
        let item = { (id: String, priority: Int) in
            ReplayTimelineDecorationItem(id: id, kind: .chip(id), startMs: 0, endMs: 0, priority: priority)
        }
        let items = [item("far", 9), item("near", 1), item("clash", 2), item("edge", 3)]
        let placed = ReplayTimelineChipPlacement.place(
            items, centres: ["far": 340, "near": 100, "clash": 120, "edge": 395],
            widths: ["far": 50, "near": 50, "clash": 50, "edge": 50], rowWidth: 400, spacing: 4)
        XCTAssertEqual(placed.map(\.id), ["near", "edge"], "clash overlaps near; far overlaps edge, which ranks higher")
        XCTAssertEqual(placed.last?.x, 350, "a chip at the end of the row is pulled inside it")
    }

    func testAChipWiderThanTheRowIsLeftOut() {
        let wide = ReplayTimelineDecorationItem(id: "wide", kind: .chip("wide"), startMs: 0, endMs: 0)
        XCTAssertEqual(ReplayTimelineChipPlacement.place([wide], centres: ["wide": 50], widths: ["wide": 120],
                                                         rowWidth: 100, spacing: 4), [])
    }
}
