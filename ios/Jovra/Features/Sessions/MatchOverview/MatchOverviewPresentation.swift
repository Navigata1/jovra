import Foundation
import JovraCore

/// Presentation shares the app's locale-aware formatting; arithmetic stays in StatsEngine.
struct MatchOverviewMetricPresentation {
    let value: String
    let fraction: String?
    init(_ stat: DerivedStat?, locale: Locale = .autoupdatingCurrent) {
        switch stat?.value {
        case .count(let count):
            value = JovraFormat.count(count, locale: locale)
            fraction = nil
        case .ratio(let ratio):
            if ratio.d > 0, let percent = ratio.pct.value {
                value = JovraFormat.percent(percent, locale: locale)
                fraction = String(localized: "\(JovraFormat.count(ratio.n, locale: locale)) of \(JovraFormat.count(ratio.d, locale: locale))",
                                  table: "Sessions.MatchOverview", locale: locale)
            } else { value = "—"; fraction = nil }
        default:
            value = "—"
            fraction = nil
        }
    }
}

enum MatchOverviewLabels {
    /// Timeline set indexes are zero-based; the player's set numbers start at one.
    static func set(index: Int, locale: Locale = .autoupdatingCurrent) -> String {
        String(localized: "Set \(JovraFormat.count(index + 1, locale: locale))", table: "Sessions.MatchOverview", locale: locale)
    }
}
