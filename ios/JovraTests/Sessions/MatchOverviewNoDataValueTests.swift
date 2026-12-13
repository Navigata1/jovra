import SwiftUI
import Testing
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
@testable import Jovra

struct MatchOverviewNoDataValueTests {
    @Test @MainActor
    func pairedTilesNeedRegularWidthAndHeightAndStandardText() {
        let pairs = MatchOverviewScreen.pairsMetrics
        #expect(pairs(.regular, .regular, .large) == true)
        #expect(pairs(.regular, .compact, .large) == false)
        #expect(pairs(.compact, .regular, .large) == false)
        #expect(pairs(.regular, .regular, .accessibility1) == false)
        #expect(pairs(.regular, .regular, .accessibility5) == false)
        #expect(pairs(nil, nil, .large) == false)
    }

    @MainActor private func measure<V: View>(_ view: V, width: CGFloat) -> CGSize {
        #if canImport(UIKit)
        let host = UIHostingController(rootView: view)
        #else
        let host = NSHostingController(rootView: view)
        #endif
        return host.sizeThatFits(in: CGSize(width: width, height: 5_000))
    }

    @Test @MainActor
    func defaultAvailabilityReservesItsSpokenRepresentation() {
        for fontSize in [34.0, 68.0] {
            let font = Font.system(size: fontSize, weight: .bold).monospacedDigit()
            let expected = measure(Text("No data", tableName: "Sessions.MatchOverview").font(font), width: 316)
            let actual = measure(MatchOverviewNoDataValue().font(font), width: 316)
            checkAvailability(actual, expected: expected, within: 316)
        }
    }

    @Test @MainActor
    func longerLocalizedAvailabilityFitsAtNarrowAndWideProposals() {
        // A synthetic expanded localization, not a claim of a shipped translation.
        let label = Text(verbatim: "No data — expanded localized availability")
        for width in [160.0, 342.0] {
            for fontSize in [34.0, 68.0] {
                let font = Font.system(size: fontSize, weight: .bold).monospacedDigit()
                let expected = measure(label.font(font), width: width)
                let actual = measure(MatchOverviewNoDataValue(label: label).font(font), width: width)
                checkAvailability(actual, expected: expected, within: width)
            }
        }
    }

    private func checkAvailability(_ actual: CGSize, expected: CGSize, within width: CGFloat) {
        #expect(actual.width.isFinite && actual.height.isFinite)
        #expect(actual.width + 0.5 >= expected.width)
        #expect(actual.width <= width + 0.5)
        #expect(actual.height + 0.5 >= expected.height)
        #expect(actual.height <= expected.height + 0.5)
    }
}
