import SwiftUI

/// Extension point: an entry in Replay's "•••" menu that presents a typed route for the moment on screen.
/// Calibration and String broke are the first two; later tickets add theirs to `ReplayToolbarPresenters.additional`.
@MainActor
protocol ReplayToolbarPresenter {
    /// Stable accessibility identifier suffix ("calibration").
    var id: String { get }
    var title: String { get }
    var symbol: String { get }
    func isAvailable(in context: ReplayContext) -> Bool
    func present(_ context: ReplayContext, router: AppRouter)
}

extension ReplayToolbarPresenter {
    func isAvailable(in context: ReplayContext) -> Bool { true }
}

/// "•••" › Calibration: the calibration sheet for the current frame.
struct CalibrationPresenter: ReplayToolbarPresenter {
    let id = "calibration"
    var title: String { String(localized: "Calibration", table: "Replay") }
    let symbol = "viewfinder"
    func present(_ context: ReplayContext, router: AppRouter) {
        router.present(sheet: .calibration(context.session, context.time))
    }
}

/// "•••" › String broke: the string-broke sheet at the current time.
struct StringBrokePresenter: ReplayToolbarPresenter {
    let id = "stringBroke"
    var title: String { String(localized: "String broke", table: "Replay") }
    let symbol = "bolt.horizontal"
    func present(_ context: ReplayContext, router: AppRouter) {
        router.present(sheet: .stringBroke(context.session, context.time))
    }
}

/// Session export also serves recordings with no scored point. A point card keeps its own bounded clip action.
struct SessionExportPresenter: ReplayToolbarPresenter {
    let id = "sessionExport"
    var title: String { String(localized: "Export clip and data", table: "Replay") }
    let symbol = "square.and.arrow.up"

    func present(_ context: ReplayContext, router: AppRouter) {
        router.present(sheet: .clipExport(context.session, nil))
    }
}

@MainActor
enum ReplayToolbarPresenters {
    /// Empty until later tickets (Highlight reel N10, Draw, Playback settings) register theirs.
    static let additional: [any ReplayToolbarPresenter] = []

    static func available(in context: ReplayContext,
                          additional: [any ReplayToolbarPresenter] = additional) -> [any ReplayToolbarPresenter] {
        ([CalibrationPresenter(), StringBrokePresenter(), SessionExportPresenter()] + additional).filter { $0.isAvailable(in: context) }
    }
}
