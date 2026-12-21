import SwiftUI

/// Extension point: an entry in Replay's "•••" menu that presents a typed route for the moment on screen.
/// Calibration and String broke are the first two; later tickets add theirs to `ReplayToolbarPresenters.additional`.
@MainActor
protocol ReplayToolbarPresenter {
    /// Stable accessibility identifier suffix ("calibration").
    var id: String { get }
    var title: String { get }
    var symbol: String { get }
    var subtitle: String? { get }
    func isAvailable(in context: ReplayContext) -> Bool
    /// The route the entry opens, when it opens one: the entry is left out while this build does not offer it
    /// (a placeholder in Release, W1-03), and comes back when its ticket replaces the placeholder.
    func destination(in context: ReplayContext) -> AppDestination?
    func present(_ context: ReplayContext, router: AppRouter)
}

extension ReplayToolbarPresenter {
    var subtitle: String? { nil }
    func isAvailable(in context: ReplayContext) -> Bool { true }
    func destination(in context: ReplayContext) -> AppDestination? { nil }
}

/// "•••" › Calibration: the calibration sheet for the current frame.
struct CalibrationPresenter: ReplayToolbarPresenter {
    let id = "calibration"
    var title: String { String(localized: "Calibration", table: "Replay") }
    let symbol = "viewfinder"
    func destination(in context: ReplayContext) -> AppDestination? { .sheet(.calibration(context.session, context.time)) }
    func present(_ context: ReplayContext, router: AppRouter) {
        router.present(sheet: .calibration(context.session, context.time))
    }
}

/// "•••" › String broke: the string-broke sheet at the current time.
struct StringBrokePresenter: ReplayToolbarPresenter {
    let id = "stringBroke"
    var title: String { String(localized: "String broke", table: "Replay") }
    let symbol = "bolt.horizontal"
    func destination(in context: ReplayContext) -> AppDestination? { .sheet(.stringBroke(context.session, context.time)) }
    func present(_ context: ReplayContext, router: AppRouter) {
        router.present(sheet: .stringBroke(context.session, context.time))
    }
}

/// Session export also serves recordings with no scored point. A point card keeps its own bounded clip action.
struct SessionExportPresenter: ReplayToolbarPresenter {
    let id = "sessionExport"
    var title: String { String(localized: "Export clip and data", table: "Replay") }
    let symbol = "square.and.arrow.up"
    // A one-line system menu entry can be only 42 pt tall on compact displays.
    var subtitle: String? { String(localized: "One clip and your match data, saved on this iPhone.", table: "Export") }
    func destination(in context: ReplayContext) -> AppDestination? { .sheet(.clipExport(context.session, nil)) }

    func present(_ context: ReplayContext, router: AppRouter) {
        router.present(sheet: .clipExport(context.session, nil))
    }
}

@MainActor
enum ReplayToolbarPresenters {
    /// Empty until later tickets (Highlight reel N10, Draw, Playback settings) register theirs.
    static let additional: [any ReplayToolbarPresenter] = []

    static func available(in context: ReplayContext,
                          additional: [any ReplayToolbarPresenter] = additional,
                          availability: RouteAvailability = .build) -> [any ReplayToolbarPresenter] {
        ([CalibrationPresenter(), StringBrokePresenter(), SessionExportPresenter()] + additional).filter { presenter in
            presenter.isAvailable(in: context) && (presenter.destination(in: context).map(availability.allows) ?? true)
        }
    }
}
