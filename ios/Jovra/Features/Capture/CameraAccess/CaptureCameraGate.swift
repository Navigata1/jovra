import Foundation

/// What the capture route does about camera access before framing (W2-06, screen spec S05 "Camera denied /
/// restricted"). Recording needs the camera and nothing else: the microphone never decides this (CLAUDE.md
/// rule 3), and a camera that is not allowed is a state card with a way forward, never an endless spinner.
enum CaptureCameraGate: Equatable {
    /// Frame and record.
    case record
    /// Show JOVRA's explanation, then Apple's own prompt.
    case explain
    /// Recording cannot start until access changes; the card says why and what still works.
    case blocked(CaptureCameraBlock)

    /// `explained` is true once JOVRA's explanation has been shown on this screen. The simulator's fixture
    /// camera (`usesFixture`) needs no camera, so iOS is never asked for it, but a camera the launch says is
    /// denied or restricted is still honoured so the card can be tested.
    init(camera: PermissionState, explained: Bool, usesFixture: Bool) {
        switch camera {
        case .authorized: self = .record
        case .denied: self = .blocked(.denied)
        case .restricted: self = .blocked(.restricted)
        case .notDetermined:
            if usesFixture { self = .record } else { self = explained ? .blocked(.notAllowed) : .explain }
        }
    }
}

/// Why the camera cannot record, with the card's copy and its actions.
enum CaptureCameraBlock: Equatable {
    /// The explanation was closed without allowing the camera; iOS has still not asked.
    case notAllowed
    /// The player turned the camera off for JOVRA; only iOS Settings turns it back on.
    case denied
    /// Screen Time or a device profile turns the camera off; nothing JOVRA or iOS Settings offers changes it.
    case restricted

    /// The card's main action, when there is one.
    enum Primary: Equatable {
        /// JOVRA's explanation again, then Apple's prompt.
        case allowCamera
        /// iOS Settings, where the player turns Camera on for JOVRA.
        case openSettings
    }

    var title: String {
        switch self {
        case .notAllowed, .denied: String(localized: "Camera access is needed to record", table: "Capture")
        case .restricted: String(localized: "Camera access is restricted on this iPhone", table: "Capture")
        }
    }

    var message: String {
        switch self {
        case .notAllowed:
            String(localized: "JOVRA records with the camera and saves the video on this iPhone first. You can still import videos you already have.", table: "Capture")
        case .denied:
            String(localized: "Turn on Camera for JOVRA in iOS Settings to record. You can still import videos you already have.", table: "Capture")
        case .restricted:
            String(localized: "Screen Time or a profile on this iPhone keeps JOVRA from using the camera, so it can't record. You can still import videos you already have.", table: "Capture")
        }
    }

    var symbol: String {
        switch self {
        case .notAllowed: "camera"
        case .denied: "video.slash"
        case .restricted: "lock"
        }
    }

    var primary: Primary? {
        switch self {
        case .notAllowed: .allowCamera
        case .denied: .openSettings
        case .restricted: nil
        }
    }

    /// Importing never needs the camera, so every state offers it.
    var offersImport: Bool { true }
}
