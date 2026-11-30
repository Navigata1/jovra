import SwiftUI
import UIKit

/// Native semantics for the visible Canvas timeline. Each drawn point has its own stable rotor target;
/// the ordinary swipe order still has one adjustable timeline before the jog and transport.
struct ReplayTimelineAccessibility: UIViewRepresentable {
    var points: [ReplayPoint]
    var current: ReplayPoint?
    var durationMs: Int
    var value: String
    var onStep: (Int) -> Void
    var onSelect: (ReplayPoint) -> Void

    func makeUIView(context: Context) -> ReplayTimelineAccessibilityView { .init(frame: .zero) }

    func updateUIView(_ view: ReplayTimelineAccessibilityView, context: Context) {
        view.configure(points: points, current: current, durationMs: durationMs, value: value,
                       onStep: onStep, onSelect: onSelect)
    }
}

@MainActor final class ReplayTimelineAccessibilityView: UIView {
    private var points: [ReplayPoint] = []
    private var current: ReplayPoint?
    private var durationMs = 0
    private var targets: [String: MarkerElement] = [:]
    private var onStep: (Int) -> Void = { _ in }
    private var onSelect: (ReplayPoint) -> Void = { _ in }
    private var rotorAvailability: (points: Bool, review: Bool) = (false, false)

    private lazy var pointsRotor = UIAccessibilityCustomRotor(name: String(localized: "Points", table: "Replay")) { [weak self] query in
        self?.result(for: query, needsReview: false)
    }
    private lazy var reviewRotor = UIAccessibilityCustomRotor(name: String(localized: "Needs review", table: "Replay")) { [weak self] query in
        self?.result(for: query, needsReview: true)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false // Pointer gestures continue to use the existing SwiftUI timeline.
        isAccessibilityElement = true
        accessibilityIdentifier = "replay.timeline"
        accessibilityLabel = String(localized: "Points timeline", table: "Replay")
        accessibilityHint = String(localized: "Swipe up or down to move to the next or previous point.", table: "Replay")
        accessibilityTraits = .adjustable
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func configure(points: [ReplayPoint], current: ReplayPoint?, durationMs: Int, value: String,
                   onStep: @escaping (Int) -> Void, onSelect: @escaping (ReplayPoint) -> Void) {
        self.points = points; self.current = current; self.durationMs = durationMs
        self.onStep = onStep; self.onSelect = onSelect
        accessibilityValue = value
        let ids = Set(points.map(\.originID))
        targets = targets.filter { ids.contains($0.key) }
        for point in points {
            let target = targets[point.originID] ?? MarkerElement(accessibilityContainer: self)
            let previous = target.point
            if previous != point || previous?.serverName != point.serverName || previous?.winnerName != point.winnerName {
                target.accessibilityLabel = point.spokenLabel
            }
            target.point = point; target.owner = self
            target.isAccessibilityElement = true
            target.accessibilityIdentifier = "replay.rotor.point." + point.originID
            let traits: UIAccessibilityTraits = current?.originID == point.originID ? [.button, .selected] : .button
            if target.accessibilityTraits != traits { target.accessibilityTraits = traits }
            targets[point.originID] = target
        }
        let availability = (!points.isEmpty, points.contains(where: \.needsReview))
        if availability != rotorAvailability {
            accessibilityCustomRotors = points.isEmpty ? [] : [pointsRotor]
            if availability.1 { accessibilityCustomRotors?.append(reviewRotor) }
            rotorAvailability = availability
        }
        updateFrames()
    }

    override func layoutSubviews() { super.layoutSubviews(); updateFrames() }
    override func accessibilityIncrement() { if isActive { onStep(1) } }
    override func accessibilityDecrement() { if isActive { onStep(-1) } }

    private var isActive: Bool { window != nil && window?.isHidden == false && !isHidden }

    private func activate(_ marker: MarkerElement) -> Bool {
        guard isActive, let point = marker.point, targets[point.originID] === marker else { return false }
        onSelect(point)
        return true
    }

    private func result(for query: UIAccessibilityCustomRotorSearchPredicate, needsReview: Bool) -> UIAccessibilityCustomRotorItemResult? {
        guard isActive, query.searchDirection == .next || query.searchDirection == .previous else { return nil }
        let item: UIAccessibilityCustomRotorItemResult? = query.currentItem
        let element = item?.targetElement as? NSObject
        let anchor: ReplayPoint?
        if let marker = element as? MarkerElement, let point = marker.point {
            guard targets[point.originID] === marker else { return nil }
            anchor = point
        } else if element === self {
            anchor = current
        } else if element == nil {
            anchor = nil // UIKit's documented first/last search.
        } else {
            return nil // A foreign or removed target cannot navigate this timeline.
        }
        let entries = needsReview ? points.filter(\.needsReview) : points
        let forward = query.searchDirection == .next
        let next: ReplayPoint?
        if let anchor, let position = entries.firstIndex(where: { $0.originID == anchor.originID }) {
            let index = position + (forward ? 1 : -1)
            next = entries.indices.contains(index) ? entries[index] : nil
        } else if let anchor {
            next = forward ? entries.first { $0.number > anchor.number } : entries.last { $0.number < anchor.number }
        } else {
            next = forward ? entries.first : entries.last
        }
        guard let point = next, let target = targets[point.originID] else { return nil }
        onSelect(point) // The existing Screen callback owns the selection and seek, not the AX target's label.
        return UIAccessibilityCustomRotorItemResult(targetElement: target, targetRange: nil)
    }

    private func updateFrames() {
        let width = max(0, bounds.width), targetWidth = min(44, width)
        for point in points {
            let centre: CGFloat
            if let time = point.startMs {
                centre = TimelineScrubInteraction.thumbCentre(frame: time, frameCount: max(durationMs, 1) + 1,
                                                               width: width, inset: EventTimeline.currentSize / 2)
            } else {
                centre = width / 2 // Untimed metadata has no invented position on the recording clock.
            }
            targets[point.originID]?.accessibilityFrameInContainerSpace = CGRect(
                x: min(max(0, centre - targetWidth / 2), max(0, width - targetWidth)),
                y: 0, width: targetWidth, height: bounds.height)
        }
    }

    /// Virtual accessibility elements describe the real Canvas markers; they add no hidden visual controls.
    /// Keeping them rotor-only avoids inserting 124 extra stops between the timeline and the jog strip.
    private final class MarkerElement: UIAccessibilityElement {
        var point: ReplayPoint?
        weak var owner: ReplayTimelineAccessibilityView?
        override func accessibilityActivate() -> Bool { owner?.activate(self) ?? false }
    }
}
