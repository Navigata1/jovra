import XCTest

/// Xcode's automated accessibility audit, run over the whole of a scrolling screen, with the
/// documented exceptions (docs/DEVELOPING.md, "What the UI smoke test checks").
///
/// The audit runs on the screen as first shown, then again one, two, … slow swipes further down
/// (each swipe shorter than the viewport) until the end of the screen, so anything first seen cut
/// off by the tab bar is audited fully visible at a later step.
///
/// The audit scrolls the page by itself (22 pt to over 2,000 pt on JOVRA-T06). A contrast or element-detection
/// issue found while it moved the page was sampled from pixels that no longer sit under the reported
/// frames (on JOVRA-T06, high-contrast headings such as Home's "This week" failed this way); when the
/// page moved during an audit, those issues are set aside, logged, and the audit is repeated once at the
/// settled position, where they count like any other.
///
/// Exceptions, each logged when used:
/// - *Dynamic Type on tab bar titles*: they cap at xxxLarge and the Large Content Viewer takes over
///   (JovraTabBar), like the system tab bar. The audit reports a capped title as "may be clipped at
///   larger Dynamic Type sizes". Only the dynamicType audit, and only inside the tab bar's frame, is
///   exempt: a tab title that is actually clipped or truncated still fails the textClipped audit.
/// - *Contrast and element detection on clipped content*: an element that is not a tab bar item, under
///   the status-bar backdrop, or reaching into the tab bar or within `edgeBand` of it. There the audit
///   samples the backdrop, the bar or the chartreuse Record circle instead of the element, and its text
///   recognition sees text it cannot match to an element ("Potentially inaccessible text"). Each slow
///   swipe moves the page by more than `edgeBand` and less than the visible height, and every screen
///   ends with 32 pt of padding, so every element is audited clear of both bars at some step. Every
///   other audit type fails wherever the element is.
/// - *Unplaced contrast under the tab bar* (opt-in per call, `allowUnplacedContrastUnderTabBar`): a contrast
///   finding with no element whose description is exactly "Contrast failed for SwiftUI.AccessibilityNode", on a
///   tab screen at the settled position, while scroll-content text sits under the tab bar or within `edgeBand`
///   of it. Found on S07 at AX5 (T26): the audit names a SwiftUI child node it cannot hand back as an element, so
///   the clipped-content exception above cannot place it; at the failing position the Files and Google Drive
///   tiles' text ran under the bar's backdrop. Every such text is audited clear of the bar at a later step,
///   where any contrast finding on it fails. Logged with the text under the bar each time it is used. Found again on
///   Home in system Light (T19, #581) after the audit itself moved the page and left card text under the bar; Home's
///   audits and the system-appearance smoke test opt in.
/// - *Unattributed finding on cut scroll content* (opt-in per call, `allowUnattributedCropContrast`): a contrast or
///   element-detection finding with no element, at a first (not repeated) pass, while some scroll content is cut by
///   the viewport's edge on a screen with no tab bar. Found on the Profile hub's edit screen (T18): a goal-chip row
///   cut by the bottom of the screen at the first step. That content is audited fully visible at a later step.
/// - *Pinned bottom bar*: an element marked `screen.bottomBar` (onboarding's Continue) bounds the visible page like
///   the tab bar, for the clipped-content exception above.
enum AccessibilityAudit {
    static let unplacedSwiftUINodeContrast = "Contrast failed for SwiftUI.AccessibilityNode"

    /// Text whose frame reaches into the band above the tab bar or lies beneath it, on screen.
    static func isUnderTabBar(frame: CGRect, tabBarTop: CGFloat, screenBottom: CGFloat) -> Bool {
        guard !frame.isNull, !frame.isEmpty, tabBarTop.isFinite else { return false }
        return frame.maxY > tabBarTop - edgeBand && frame.minY < screenBottom
    }

    /// The opt-in exception above: only an element-less contrast finding on an unplaceable SwiftUI node, and only
    /// while some scroll-content text is under the tab bar.
    static func isUnplacedContrastUnderTabBar(type: XCUIAccessibilityAuditType, hasElement: Bool, detail: String,
                                              textUnderTabBar: [String]) -> Bool {
        type == .contrast && !hasElement && detail == unplacedSwiftUINodeContrast && !textUnderTabBar.isEmpty
    }

    // A caller that starts below the top captures this bound before moving the page.
    static func pageTop(onTabScreen: Bool, lockupTop: CGFloat, explicit: CGFloat?, accessoryTop: CGFloat? = nil) -> CGFloat {
        explicit ?? (onTabScreen ? min(lockupTop, accessoryTop ?? lockupTop) - 8 : 0)
    }

    static func scrollViewport(_ scrollFrame: CGRect, in appFrame: CGRect, top: CGFloat) -> CGRect {
        guard !scrollFrame.isNull, !scrollFrame.isEmpty, !scrollFrame.isInfinite,
              !appFrame.isNull, !appFrame.isEmpty, !appFrame.isInfinite,
              [scrollFrame.minX, scrollFrame.maxX, scrollFrame.minY, scrollFrame.maxY,
               appFrame.minX, appFrame.maxX, appFrame.minY, appFrame.maxY, top].allSatisfy({ $0.isFinite }) else { return .null }
        let intersection = scrollFrame.intersection(appFrame)
        let visibleTop = max(intersection.minY, top)
        guard !intersection.isNull, !intersection.isEmpty, visibleTop < intersection.maxY else { return .null }
        return CGRect(x: intersection.minX, y: visibleTop, width: intersection.width,
                      height: intersection.maxY - visibleTop)
    }

    static func shouldDeferRenderingIssue(type: XCUIAccessibilityAuditType, frame: CGRect,
                                         scrollFrame: CGRect, appFrame: CGRect, top: CGFloat, bottom: CGFloat,
                                         isScrollDescendant: @autoclosure () -> Bool, allowsBarDeferral: Bool) -> Bool {
        guard type == .contrast || type == .elementDetection else { return false }
        let viewport = scrollViewport(scrollFrame, in: appFrame, top: top)
        if isOccludedScrollIssue(type: type, frame: frame, viewport: viewport,
                                 isScrollDescendant: isScrollDescendant()) { return true }
        // Top findings require the confirmed scroll-membership/viewport path above.
        // Preserve the pre-existing bottom edge-band policy.
        return allowsBarDeferral && frame.maxY > bottom - edgeBand
    }

    /// A renderer cannot assess a scrolling node whose pixels are cropped by its own viewport.
    /// Membership must be established from the scroll subtree; geometry alone must not exempt a
    /// fixed header control. Text clipping and all semantic/interaction findings always fail.
    static func isOccludedScrollIssue(type: XCUIAccessibilityAuditType, frame: CGRect,
                                      viewport: CGRect, isScrollDescendant: @autoclosure () -> Bool) -> Bool {
        guard type == .contrast || type == .elementDetection,
              !viewport.isNull, !viewport.isEmpty,
              !frame.isNull, !frame.isEmpty,
              [frame.minY, frame.maxY, viewport.minY, viewport.maxY].allSatisfy({ $0.isFinite }) else { return false }
        return (frame.minY < viewport.minY || frame.maxY > viewport.maxY) && isScrollDescendant()
    }

    /// A contrast or element-detection finding the audit could not attach to any element (its text recognition read
    /// text it cannot match), made while some scroll content is cut by the viewport's edge. The cut text is the likely
    /// source, as for `isOccludedScrollIssue`; that content is audited fully visible at a later scroll step, where an
    /// unattributed finding fails as usual. With nothing cropped, an unattributed finding always fails.
    static func isUnattributedCropIssue(type: XCUIAccessibilityAuditType, hasElement: Bool, scrollContentIsCropped: Bool) -> Bool {
        (type == .contrast || type == .elementDetection) && !hasElement && scrollContentIsCropped
    }

    /// XCTest's "Audit failed to complete in time".
    static func isTimeout(_ error: NSError) -> Bool {
        error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56
    }

    /// `types` split into individual audit types, so a timed-out audit can be repeated in smaller parts.
    /// Together the parts are exactly `types`.
    static func singleTypes(in types: XCUIAccessibilityAuditType) -> [XCUIAccessibilityAuditType] {
        let all: [XCUIAccessibilityAuditType] = [.contrast, .elementDetection, .hitRegion, .sufficientElementDescription,
                                                 .dynamicType, .textClipped, .trait]
        var parts = all.filter { types.contains($0) }
        // Any type not named above (a newer SDK's) still runs, in one last part.
        let rest = types.subtracting(XCUIAccessibilityAuditType(parts))
        if !rest.isEmpty { parts.append(rest) }
        return parts
    }

    /// A contrast finding on text that is nothing but a dash ("—", no data). The glyph covers too few
    /// pixels for the renderer to measure; its colour role is proved ≥ 4.5:1 by ColorRoleContrastTests.
    static func isGlyphOnlyContrastIssue(type: XCUIAccessibilityAuditType, label: String) -> Bool {
        type == .contrast && !label.isEmpty && label.allSatisfy { "—–-".contains($0) }
    }

    /// Height of the band above the tab bar in which contrast sampling is unreliable.
    static let edgeBand: CGFloat = 16
    static let maximumSteps = 6
    /// Scroll settling: the page counts as still when the screen title moves less than 0.5 pt between
    /// two reads `settleInterval` apart, checked at most `settleChecks` times.
    static let settleInterval: TimeInterval = 0.3
    static let settleChecks = 10

    /// A readable name for the log (the type prints as its raw value).
    static func name(of type: XCUIAccessibilityAuditType) -> String {
        let names: [(XCUIAccessibilityAuditType, String)] = [
            (.contrast, "contrast"), (.elementDetection, "elementDetection"), (.hitRegion, "hitRegion"),
            (.sufficientElementDescription, "sufficientElementDescription"), (.dynamicType, "dynamicType"),
            (.textClipped, "textClipped"), (.trait, "trait"),
        ]
        return names.first { $0.0 == type }?.1 ?? "audit type \(type.rawValue)"
    }
}

extension XCTestCase {
    /// Audits every part of the current screen for `types` (all audits by default).
    @MainActor
    func auditPanes(_ app: XCUIApplication, first: String, second: String) throws {
        // The system inspects the whole window during each scroll. Require both panes
        // and sweep each one, using each element's own viewport for cropped pixels.
        for (anchor, peer) in [(first, second), (second, first)] {
            let other = app.scrollViews.containing(.any, identifier: peer)
            guard other.count == 1 else { return XCTFail("Expected one companion pane containing " + peer) }
            guard !other.firstMatch.descendants(matching: .any).matching(identifier: anchor).firstMatch.exists else {
                return XCTFail("Both audit markers are inside one pane: " + anchor + ", " + peer)
            }
            try auditScreen(app, scrollAnchor: anchor, companion: (other.firstMatch, peer))
        }
    }

    @MainActor
    /// `pageTop` is a measured, stable top boundary. A caller starting a tab page after scrolling
    /// captures it at the initial content edge, before moving the lockup out of view. Full-screen
    /// pages may supply their fixed header boundary. Only confirmed scroll descendants are deferred there.
    func auditScreen(_ app: XCUIApplication, for types: XCUIAccessibilityAuditType = .all, scrollIdentifier: String? = nil,
                     scrollAnchor: String? = nil, companion: (pane: XCUIElement, anchor: String)? = nil, pageTop: CGFloat? = nil, allowUnplacedContrastUnderTabBar: Bool = false,
                     allowUnattributedCropContrast: Bool = false, retryTimedOutAudit: Bool = true,
                     bottomMarker: String? = nil) throws {
        // On a tab screen the lockup is the first row, Space.x1 (8 pt) below the status-bar backdrop.
        let lockup = app.descendants(matching: .any).matching(identifier: "brand.lockup").firstMatch
        let foreground = scrollIdentifier != nil || scrollAnchor != nil
        let onTabScreen = !foreground && app.otherElements["tabBar"].exists && lockup.exists
        let visibleTop = AccessibilityAudit.pageTop(onTabScreen: onTabScreen,
                                                     lockupTop: onTabScreen ? lockup.frame.minY : 0, explicit: pageTop)
        let scrollView: XCUIElement
        let title: XCUIElement
        if let scrollAnchor {
            // Capture has separate preview and status panes. Neither owns a screen.title.
            let panes = app.scrollViews.containing(.any, identifier: scrollAnchor)
            guard panes.count == 1 else { return XCTFail("Expected one pane containing " + scrollAnchor) }
            scrollView = panes.firstMatch
            title = scrollView.descendants(matching: .any).matching(identifier: scrollAnchor).firstMatch
        } else {
            scrollView = scrollIdentifier.map { app.scrollViews[$0] } ?? app.scrollViews.firstMatch
            title = scrollIdentifier == nil ? app.staticTexts.matching(identifier: "screen.title").firstMatch
                : scrollView.staticTexts.matching(identifier: "screen.title").firstMatch
        }
        if foreground, !scrollView.exists || !title.exists {
            XCTFail("Missing foreground scroll view or marker: " + (scrollAnchor ?? scrollIdentifier ?? "")); return
        }
        let initialY = bottomMarker == nil ? 0 : title.frame.minY
        try auditVisibleScreen(app, for: types, visibleTop: visibleTop, marker: title, scrollView: scrollView, companion: companion, foregroundModal: foreground,
                                   allowUnplacedContrastUnderTabBar: allowUnplacedContrastUnderTabBar,
                                   allowUnattributedCropContrast: allowUnattributedCropContrast,
                                   retryTimedOutAudit: retryTimedOutAudit)
        guard scrollView.exists, title.exists else {
            if foreground { XCTFail("Foreground scroll view or marker vanished during the audit") }
            return
        }
        // The audit itself may move the scroll position, so each step starts again from the top and
        // scrolls `step` slow swipes down; it stops once another swipe no longer moves the page.
        var previousTitleY = bottomMarker == nil ? title.frame.minY : initialY
        var coveredBottom = false
        for step in 1...AccessibilityAudit.maximumSteps {
            scrollToTop(scrollView, foregroundTitle: foreground ? title : nil)
            for _ in 0..<step {
                if let bottomMarker {
                    // Place the last row inside the viewport without overscrolling
                    // to the end. Every page must overlap its predecessor.
                    let last = scrollView.descendants(matching: .any)[bottomMarker]
                    let frame = scrollView.frame.intersection(app.frame)
                    let distance = min(frame.height * 0.6, max(0, last.frame.maxY - frame.maxY + 24))
                    if distance > 1 {
                        let start = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                        start.press(forDuration: 0.01, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
                                    withVelocity: .slow, thenHoldForDuration: 0.1)
                    }
                } else {
                    scrollView.swipeUp(velocity: .slow)
                }
            }
            waitForScrollingToSettle(title)
            let titleY = title.frame.minY
            if let bottomMarker {
                let viewport = scrollView.frame.intersection(app.frame)
                let last = scrollView.descendants(matching: .any)[bottomMarker]
                XCTAssertTrue(last.exists, "Missing final audit marker")
                let advance = previousTitleY - titleY
                XCTAssertGreaterThanOrEqual(advance, -1)
                XCTAssertLessThanOrEqual(advance, viewport.height * 0.75, "Audit pages must overlap")
                coveredBottom = !last.frame.isEmpty && viewport.contains(last.frame)
                print("audit: advanced \(advance) pt in \(viewport.height) pt, last row visible: \(coveredBottom)")
            }
            guard abs(titleY - previousTitleY) > 1 else { break }
            previousTitleY = titleY
            try auditVisibleScreen(app, for: types, visibleTop: visibleTop, marker: title, scrollView: scrollView, companion: companion, foregroundModal: foreground,
                                   allowUnplacedContrastUnderTabBar: allowUnplacedContrastUnderTabBar,
                                   allowUnattributedCropContrast: allowUnattributedCropContrast,
                                   retryTimedOutAudit: retryTimedOutAudit)
        }
        if bottomMarker != nil { XCTAssertTrue(coveredBottom, "The audit must include the whole final row") }
        scrollToTop(scrollView, foregroundTitle: foreground ? title : nil)
    }

    @MainActor
    private func scrollToTop(_ scrollView: XCUIElement, foregroundTitle: XCUIElement? = nil) {
        guard let foregroundTitle else {
            for _ in 0..<3 { scrollView.swipeDown(velocity: .fast) }
            return
        }
        var startY = 0.2
        for _ in 0..<12 {
            // A short allowance starts the pan recognizer; stop before a second pull at the top.
            let remaining = scrollView.frame.minY - foregroundTitle.frame.minY
            if remaining <= 1 { return }
            let distance = min(remaining + 16, scrollView.frame.height * 0.45)
            // Replay has a full-width jog control and timeline in the middle of its pane.
            // Use its padded trailing gutter so a vertical pan cannot scrub the recording.
            let panX: CGFloat = scrollView.identifier == "replay.scroll" ? 0.97 : 0.5
            let start = scrollView.coordinate(withNormalizedOffset: CGVector(dx: panX, dy: startY))
            let before = foregroundTitle.frame.minY
            start.press(forDuration: 0.01, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
                        withVelocity: .slow, thenHoldForDuration: 0.1)
            waitForScrollingToSettle(foregroundTitle)
            // The jog control takes a pan that starts beside it, gutter included. Start the next one at another height.
            if abs(foregroundTitle.frame.minY - before) < 1 { startY = startY == 0.2 ? 0.35 : 0.2 }
        }
        XCTFail("Foreground scroll did not reach its top boundary")
    }

    /// Whether any element inside the scroll view is cut by the viewport's top or bottom edge right now.
    @MainActor
    private func isScrollContentCropped(_ scrollView: XCUIElement, in app: XCUIApplication) -> Bool {
        guard scrollView.exists else { return false }
        let viewport = scrollView.frame.intersection(app.frame)
        guard !viewport.isNull, !viewport.isEmpty else { return false }
        return scrollView.descendants(matching: .any).allElementsBoundByIndex.contains { element in
            let frame = element.frame
            return !frame.isEmpty && frame.intersects(viewport)
                && AccessibilityAudit.isOccludedScrollIssue(type: .contrast, frame: frame, viewport: viewport, isScrollDescendant: true)
        }
    }

    /// A swipe returns while the page may still be decelerating; an audit taken then samples pixels
    /// that no longer sit under the elements' reported frames. Waits until `marker` holds still.
    @MainActor
    func waitForScrollingToSettle(_ marker: XCUIElement) {
        var previous = marker.frame.minY
        for _ in 0..<AccessibilityAudit.settleChecks {
            Thread.sleep(forTimeInterval: AccessibilityAudit.settleInterval)
            let current = marker.frame.minY
            if abs(current - previous) < 0.5 { return }
            previous = current
        }
        print("audit: scrolling did not settle after \(AccessibilityAudit.settleChecks) checks")
    }

    /// Audits the screen as it is. The audit scrolls a partly hidden element into view by itself, and
    /// a rendering-dependent issue (contrast, element detection) found while it moved the page was
    /// sampled from pixels that no longer sit under the reported frames. If the page moved during the
    /// audit, such issues are set aside and the audit is repeated once at the settled position; the
    /// repeat's result is the one that counts.
    @MainActor
    private func auditVisibleScreen(_ app: XCUIApplication, for types: XCUIAccessibilityAuditType, visibleTop: CGFloat,
                                    marker: XCUIElement, scrollView: XCUIElement, companion: (pane: XCUIElement, anchor: String)?, foregroundModal: Bool,
                                    allowUnplacedContrastUnderTabBar: Bool = false, allowUnattributedCropContrast: Bool = false,
                                    retryTimedOutAudit: Bool = true,
                                    isRepeat: Bool = false) throws {
        let tabBar = app.otherElements["tabBar"]
        let hasForegroundTabBar = !foregroundModal && tabBar.exists
        // A pinned bottom action bar (`screen.bottomBar`, e.g. onboarding's Continue) covers the page like the tab bar.
        let bottomBar = app.otherElements["screen.bottomBar"]
        let barTop = bottomBar.exists ? bottomBar.frame.minY : app.frame.maxY
        let visibleBottom = min(hasForegroundTabBar ? tabBar.frame.minY : app.frame.maxY, barTop)
        let tabBarFrame = hasForegroundTabBar ? tabBar.frame : .null
        let peer = companion.map { $0.pane.descendants(matching: .any).matching(identifier: $0.anchor).firstMatch }
        let markers = [marker, peer].compactMap { $0 }.filter { $0.exists }
        if companion != nil, markers.count != 2 { return XCTFail("A paired audit lost a pane marker") }
        let origins = markers.map { $0.frame.minY }
        @MainActor
        func movement() -> CGFloat? {
            for (element, y) in zip(markers, origins) {
                let distance = element.frame.minY - y
                if abs(distance) > 1 { return distance }
            }
            return nil
        }
        var setAside: [String] = []
        var textUnderTabBar: [String]?
        func textUnderTabBarNow() -> [String] {
            guard let snapshot = try? scrollView.snapshot() else { return [] }
            var found: [String] = []
            var stack = [snapshot]
            while let node = stack.popLast() {
                stack.append(contentsOf: node.children)
                if node.elementType == .staticText,
                   AccessibilityAudit.isUnderTabBar(frame: node.frame, tabBarTop: tabBarFrame.minY, screenBottom: app.frame.maxY) {
                    found.append("“\(node.label)” \(node.frame)")
                }
            }
            return found
        }
        let handler: (XCUIAccessibilityAuditIssue) -> Bool = { issue in
            guard let element = issue.element else {
                // A rendered finding with no element (text recognition) cannot be placed; if the page
                // moved during the audit it was read from stale pixels, so it is set aside like the rest.
                let isRendered = issue.auditType == .contrast || issue.auditType == .elementDetection
                if isRendered, !isRepeat, let distance = movement() {
                    print("audit: \(AccessibilityAudit.name(of: issue.auditType)) issue with no element set aside: the audit moved the page by \(distance) pt (\(issue.compactDescription))")
                    setAside.append(issue.compactDescription)
                    return true
                }
                if allowUnplacedContrastUnderTabBar, hasForegroundTabBar, issue.auditType == .contrast,
                   issue.detailedDescription == AccessibilityAudit.unplacedSwiftUINodeContrast {
                    // One snapshot per audit pass, not one query per text: the audit has its own time limit.
                    let underBar = textUnderTabBar ?? textUnderTabBarNow()
                    textUnderTabBar = underBar
                    if AccessibilityAudit.isUnplacedContrastUnderTabBar(type: issue.auditType, hasElement: false,
                                                                        detail: issue.detailedDescription, textUnderTabBar: underBar) {
                        print("audit: contrast issue with no element ignored (\(issue.compactDescription); \(issue.detailedDescription)): unplaceable SwiftUI node while text is under the tab bar at \(tabBarFrame.minY): \(underBar)")
                        return true
                    }
                }
                if allowUnattributedCropContrast, !isRepeat, AccessibilityAudit.isUnattributedCropIssue(
                    type: issue.auditType, hasElement: false,
                    scrollContentIsCropped: self.isScrollContentCropped(scrollView, in: app)) {
                    print("audit: \(AccessibilityAudit.name(of: issue.auditType)) issue with no element while scroll content is cut by the viewport: assessed when visible (\(issue.compactDescription))")
                    return true
                }
                print("audit: \(AccessibilityAudit.name(of: issue.auditType)) issue with no element: FAILS (\(issue.compactDescription); \(issue.detailedDescription))")
                return false
            }
            // Tab bar titles stop growing at xxxLarge, like the system tab bar; the Large Content
            // Viewer shows them enlarged. The audit reports the cap as a Dynamic Type issue: exempt
            // inside the bar only. Text clipping is never exempt.
            if issue.auditType == .dynamicType, tabBarFrame.contains(element.frame) {
                print("audit: ignored dynamic type on tab bar “\(element.label)” (capped titles, Large Content Viewer)")
                return true
            }
            if AccessibilityAudit.isGlyphOnlyContrastIssue(type: issue.auditType, label: element.label) {
                print("audit: contrast on the lone dash “\(element.label)” ignored (too few pixels to sample; colour role tested)")
                return true
            }
            let frame = element.frame
            let isRendered = issue.auditType == .contrast || issue.auditType == .elementDetection
            if isRendered, !isRepeat, let distance = movement() {
                print("audit: \(AccessibilityAudit.name(of: issue.auditType)) issue on “\(element.label)” at \(frame) set aside: the audit moved the page by \(distance) pt")
                setAside.append(element.label)
                return true
            }
            let isTabBarItem = element.identifier.hasPrefix("tab.")
            let isInBottomBar = bottomBar.exists && bottomBar.frame.contains(frame)
            let appFrame = isRendered ? app.frame : CGRect.null
            for pane in [scrollView, companion?.pane].compactMap({ $0 }) where isRendered {
                let scrollFrame = pane.exists ? pane.frame : CGRect.null
                // Resolving each matching XCTest element can cross the process boundary.
                // Check membership only when the finding crosses the viewport edge.
                @MainActor
                func belongsToScroll() -> Bool {
                    let matches = pane.descendants(matching: element.elementType).matching(
                        NSPredicate(format: "identifier == %@ AND label == %@", element.identifier, element.label)
                    ).allElementsBoundByIndex
                    return matches.contains { $0.frame == frame }
                }
                let deferred = AccessibilityAudit.shouldDeferRenderingIssue(
                    type: issue.auditType, frame: frame, scrollFrame: scrollFrame, appFrame: appFrame,
                    top: visibleTop, bottom: visibleBottom, isScrollDescendant: belongsToScroll(),
                    allowsBarDeferral: !isTabBarItem && !isInBottomBar)
                if deferred {
                    let viewport = AccessibilityAudit.scrollViewport(scrollFrame, in: appFrame, top: visibleTop)
                    print("audit: \(AccessibilityAudit.name(of: issue.auditType)) issue on “\(element.label)” at \(frame), viewport \(viewport), visible \(visibleTop)–\(visibleBottom): ignored (confirmed crop or existing bottom edge band)")
                    return true
                }
            }
            print("audit: \(AccessibilityAudit.name(of: issue.auditType)) issue on “\(element.label)” at \(frame), visible \(visibleTop)–\(visibleBottom): FAILS (\(issue.compactDescription))")
            return false
        }
        do {
            try app.performAccessibilityAudit(for: types, handler)
        } catch let error as NSError where retryTimedOutAudit && AccessibilityAudit.isTimeout(error) {
            // A long page on a busy machine can exceed the audit's own time limit. The same audit then
            // runs one type at a time, each with less to do; every finding is handled the same way.
            print("audit: timed out auditing every type at once; repeating one type at a time")
            for type in AccessibilityAudit.singleTypes(in: types) {
                print("audit: auditing \(AccessibilityAudit.name(of: type)) alone")
                try app.performAccessibilityAudit(for: type, handler)
            }
        }
        guard !setAside.isEmpty else { return }
        for element in markers { waitForScrollingToSettle(element) }
        print("audit: repeating the audit at the settled position for \(setAside)")
        try auditVisibleScreen(app, for: types, visibleTop: visibleTop, marker: marker, scrollView: scrollView, companion: companion, foregroundModal: foregroundModal,
                               allowUnplacedContrastUnderTabBar: allowUnplacedContrastUnderTabBar,
                               allowUnattributedCropContrast: allowUnattributedCropContrast,
                               retryTimedOutAudit: retryTimedOutAudit, isRepeat: true)
    }
}
