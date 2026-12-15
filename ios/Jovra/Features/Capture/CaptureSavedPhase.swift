import JovraCore
import SwiftUI

/// The library can acknowledge a partial journal without verifying any video.
struct CaptureSavedPhase: View {
    var recording: SessionRecording
    var isFixture: Bool
    /// Opens the processing route for this recording (T27); nil hides the action.
    var seeProcessing: (() -> Void)? = nil
    var openLibrary: () -> Void
    var done: () -> Void

    private var verified: Bool { CaptureRecordingCopy.verified(recording) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            if isFixture { SampleBadge(onForest: true).accessibilityIdentifier("capture.sample") }
            Label {
                Text(verbatim: verified ? CaptureRecordingCopy.savedOnDevice : CaptureRecordingCopy.savedState(recording))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: verified ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(.jovra(verified ? .positiveInk : .attentionInk))
                    .accessibilityHidden(true)
            }
            .font(.jovraHeadline)
            .foregroundStyle(.jovra(.textPrimary))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(verified ? "capture.saved" : "capture.unverified")
            if verified || !recording.gaps.isEmpty || CaptureRecordingCopy.automaticStopReason(recording) != nil {
                VStack(alignment: .leading, spacing: Space.x1) {
                    if verified, let last = recording.segments.last {
                        Text(verbatim: CaptureRecordingCopy.savedThrough(last.startMs + last.durationMs))
                            .font(.body.monospacedDigit())
                            .foregroundStyle(.jovra(.textPrimary))
                            .accessibilityIdentifier("capture.saved.duration")
                    }
                    // The engine stopped by itself (storage or battery): say why, from the stored capture events.
                    if let reason = CaptureRecordingCopy.automaticStopReason(recording) {
                        Text(verbatim: reason)
                            .font(.jovraBody.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.jovra(.textPrimary))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("capture.saved.reason")
                    }
                    if verified {
                        Text(verbatim: CaptureRecordingCopy.savedState(recording))
                            .font(.jovraBody)
                            .foregroundStyle(.jovra(.textSecondary))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("capture.saved.state")
                    }
                    CaptureGapList(gaps: recording.gaps, ink: .textSecondary)
                }
                .jovraCard()
            }
            if verified, let seeProcessing {
                Button(String(localized: "See processing", table: "Processing"), action: seeProcessing)
                    .buttonStyle(JovraButtonStyle(kind: .accent, fullWidth: true))
                    .accessibilityIdentifier("capture.processing")
            }
            Button(String(localized: "Open library", table: "Sessions.Library"), action: openLibrary)
                .buttonStyle(JovraButtonStyle(kind: !verified || seeProcessing == nil ? .accent : .secondary, fullWidth: true))
                .accessibilityIdentifier("capture.openLibrary")
            Button(String(localized: "Done", table: "Capture"), action: done)
                .buttonStyle(.jovraSecondary)
                .accessibilityIdentifier("capture.done")
        }
    }
}
