import XCTest

/// Captured renderer issue: a scrolling label at y102 was sampled under a fixed header;
/// visible labels and fixed controls must keep failing actual reported audit findings.
final class ScrollViewportAuditTests: XCTestCase {
    private let viewport = CGRect(x: 0, y: 138, width: 402, height: 736)
    private let occludedLabel = CGRect(x: 36, y: 102, width: 81, height: 20)

    func testRenderingOnlyOnConfirmedOccludedScrollingContentIsDeferred() {
        for type in [XCUIAccessibilityAuditType.contrast, .elementDetection] {
            XCTAssertTrue(AccessibilityAudit.isOccludedScrollIssue(type: type, frame: occludedLabel, viewport: viewport, isScrollDescendant: true))
            XCTAssertTrue(AccessibilityAudit.isOccludedScrollIssue(type: type, frame: CGRect(x: 36, y: 130, width: 81, height: 20), viewport: viewport, isScrollDescendant: true))
        }
    }

    func testVisibleScrollingAndFixedHeaderFindingsAreNeverDeferred() {
        for type in [XCUIAccessibilityAuditType.contrast, .elementDetection] {
            XCTAssertFalse(AccessibilityAudit.isOccludedScrollIssue(type: type, frame: CGRect(x: 36, y: 150, width: 81, height: 20), viewport: viewport, isScrollDescendant: true))
            XCTAssertFalse(AccessibilityAudit.isOccludedScrollIssue(type: type, frame: CGRect(x: 16, y: 78, width: 44, height: 44), viewport: viewport, isScrollDescendant: false))
        }
    }

    func testSubtreeMembershipIsReadOnlyWhenItCanChangeTheResult() {
        var reads = 0
        func membership(_ answer: Bool) -> Bool {
            reads += 1
            return answer
        }
        let visible = CGRect(x: 10, y: 200, width: 80, height: 20)
        XCTAssertFalse(AccessibilityAudit.isOccludedScrollIssue(type: .contrast, frame: visible,
                                                               viewport: viewport, isScrollDescendant: membership(true)))
        XCTAssertFalse(AccessibilityAudit.isOccludedScrollIssue(type: .textClipped, frame: occludedLabel,
                                                               viewport: viewport, isScrollDescendant: membership(true)))
        XCTAssertEqual(reads, 0)
        XCTAssertFalse(AccessibilityAudit.isOccludedScrollIssue(type: .contrast, frame: occludedLabel,
                                                               viewport: viewport, isScrollDescendant: membership(false)))
        XCTAssertTrue(AccessibilityAudit.isOccludedScrollIssue(type: .contrast, frame: occludedLabel,
                                                              viewport: viewport, isScrollDescendant: membership(true)))
        XCTAssertEqual(reads, 2)
    }

    func testTextClippingAndEveryNonRenderingIssueStillFailEvenWhenOccluded() {
        for type in [XCUIAccessibilityAuditType.textClipped, .dynamicType, .hitRegion, .sufficientElementDescription, .trait] {
            XCTAssertFalse(AccessibilityAudit.isOccludedScrollIssue(type: type, frame: occludedLabel, viewport: viewport, isScrollDescendant: true))
        }
        XCTAssertFalse(AccessibilityAudit.isOccludedScrollIssue(type: .contrast, frame: occludedLabel, viewport: .null, isScrollDescendant: true))
        XCTAssertFalse(AccessibilityAudit.isOccludedScrollIssue(type: .contrast, frame: occludedLabel, viewport: .zero, isScrollDescendant: true))
        XCTAssertFalse(AccessibilityAudit.isOccludedScrollIssue(type: .contrast, frame: .null, viewport: viewport, isScrollDescendant: true))
        XCTAssertFalse(AccessibilityAudit.isOccludedScrollIssue(type: .all, frame: occludedLabel, viewport: viewport, isScrollDescendant: true))
    }

    func testExplicitTopStaysStableWhenTheLockupHasScrolledAway() {
        XCTAssertEqual(AccessibilityAudit.pageTop(onTabScreen: true, lockupTop: -400, explicit: 64), 64)
        XCTAssertEqual(AccessibilityAudit.pageTop(onTabScreen: true, lockupTop: 72, explicit: nil), 64)
        XCTAssertEqual(AccessibilityAudit.pageTop(onTabScreen: false, lockupTop: 0, explicit: 138), 138)
    }

    func testTallerCentredAccessoryDoesNotShiftTheCapturedContentEdge() {
        XCTAssertEqual(AccessibilityAudit.pageTop(onTabScreen: true, lockupTop: 78, explicit: nil, accessoryTop: 72), 64)
    }

    func testCapturedSampleCropAndFullyVisibleFindingKeepDifferentOutcomes() {
        let app = CGRect(x: 0, y: 0, width: 402, height: 874)
        let measured = AccessibilityAudit.scrollViewport(app, in: app, top: 64)
        XCTAssertEqual(measured.minY, 64)
        // Actual 3b renderer finding, versus the earlier #581 fully visible Sample finding.
        let croppedSample = CGRect(x: 45.667, y: 55.293, width: 73.333, height: 14.333)
        let visibleSample = CGRect(x: 328, y: 567.33, width: 44, height: 14.33)
        XCTAssertTrue(AccessibilityAudit.isOccludedScrollIssue(type: .contrast, frame: croppedSample,
                                                             viewport: measured, isScrollDescendant: true))
        XCTAssertFalse(AccessibilityAudit.isOccludedScrollIssue(type: .contrast, frame: visibleSample,
                                                              viewport: measured, isScrollDescendant: true))
        var sameSample = croppedSample
        sameSample.origin.y = 96
        XCTAssertFalse(AccessibilityAudit.isOccludedScrollIssue(type: .contrast, frame: sameSample,
                                                              viewport: measured, isScrollDescendant: true))
    }

    func testTopCropRequiresRealScrollMembershipAndKeepsVisibleSampleFailures() {
        let sample = CGRect(x: 45.667, y: 55.293, width: 73.333, height: 14.333)
        for type in [XCUIAccessibilityAuditType.contrast, .elementDetection] {
            XCTAssertTrue(deferTop(type: type, frame: sample, top: 64, isScrollDescendant: true))
            XCTAssertFalse(deferTop(type: type, frame: sample, top: 64, isScrollDescendant: false))
            XCTAssertFalse(deferTop(type: type, frame: CGRect(x: 16, y: 30, width: 44, height: 44),
                                                          top: 64, isScrollDescendant: false))
            var visible = sample
            visible.origin.y = 96
            XCTAssertFalse(deferTop(type: type, frame: visible, top: 64, isScrollDescendant: true))
            XCTAssertFalse(deferTop(type: type, frame: .zero, top: 64, isScrollDescendant: true))
            XCTAssertFalse(deferTop(type: type, frame: sample, top: 900, isScrollDescendant: true))
        }
        for type in [XCUIAccessibilityAuditType.textClipped, .dynamicType, .hitRegion,
                     .sufficientElementDescription, .trait, .all] {
            XCTAssertFalse(deferTop(type: type, frame: sample, top: 64, isScrollDescendant: true))
        }
    }

    func testStableViewportRefusesInvalidOrEmptyBounds() {
        let app = CGRect(x: 0, y: 0, width: 402, height: 874)
        XCTAssertTrue(AccessibilityAudit.scrollViewport(.null, in: app, top: 64).isNull)
        XCTAssertTrue(AccessibilityAudit.scrollViewport(app, in: app, top: .infinity).isNull)
        XCTAssertTrue(AccessibilityAudit.scrollViewport(app, in: app, top: 900).isNull)
    }


    func testMissingOrInvalidViewportNeverDefersAnOtherwiseUnplacedTopFinding() {
        let app = CGRect(x: 0, y: 0, width: 402, height: 874)
        let sample = CGRect(x: 45.667, y: 55.293, width: 73.333, height: 14.333)
        for scroll in [CGRect.null, .zero, .infinite] {
            XCTAssertFalse(AccessibilityAudit.shouldDeferRenderingIssue(type: .contrast, frame: sample,
                scrollFrame: scroll, appFrame: app, top: 64, bottom: 874,
                isScrollDescendant: true, allowsBarDeferral: true))
        }
    }


    func testCompletePolicyKeepsMembershipLazyUntilARealCropNeedsIt() {
        var reads = 0
        func membership(_ answer: Bool) -> Bool { reads += 1; return answer }
        let app = CGRect(x: 0, y: 0, width: 402, height: 874)
        let cropped = CGRect(x: 45.667, y: 55.293, width: 73.333, height: 14.333)
        XCTAssertFalse(AccessibilityAudit.shouldDeferRenderingIssue(type: .textClipped, frame: cropped,
            scrollFrame: app, appFrame: app, top: 64, bottom: 874,
            isScrollDescendant: membership(true), allowsBarDeferral: false))
        XCTAssertFalse(AccessibilityAudit.shouldDeferRenderingIssue(type: .contrast,
            frame: CGRect(x: 20, y: 200, width: 80, height: 20), scrollFrame: app, appFrame: app,
            top: 64, bottom: 874, isScrollDescendant: membership(true), allowsBarDeferral: false))
        XCTAssertFalse(AccessibilityAudit.shouldDeferRenderingIssue(type: .contrast, frame: cropped,
            scrollFrame: .null, appFrame: app, top: 64, bottom: 874,
            isScrollDescendant: membership(true), allowsBarDeferral: false))
        XCTAssertEqual(reads, 0)
        XCTAssertFalse(AccessibilityAudit.shouldDeferRenderingIssue(type: .contrast, frame: cropped,
            scrollFrame: app, appFrame: app, top: 64, bottom: 874,
            isScrollDescendant: membership(false), allowsBarDeferral: false))
        XCTAssertTrue(AccessibilityAudit.shouldDeferRenderingIssue(type: .contrast, frame: cropped,
            scrollFrame: app, appFrame: app, top: 64, bottom: 874,
            isScrollDescendant: membership(true), allowsBarDeferral: false))
        XCTAssertEqual(reads, 2)
    }

    private func deferTop(type: XCUIAccessibilityAuditType, frame: CGRect, top: CGFloat,
                          isScrollDescendant: Bool) -> Bool {
        let app = CGRect(x: 0, y: 0, width: 402, height: 874)
        return AccessibilityAudit.shouldDeferRenderingIssue(type: type, frame: frame, scrollFrame: app,
            appFrame: app, top: top, bottom: 874, isScrollDescendant: isScrollDescendant, allowsBarDeferral: true)
    }

}
