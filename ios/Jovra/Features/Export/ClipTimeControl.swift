import SwiftUI

/// One clip boundary: its time on the session clock as m:ss with tenths, between "earlier" and "later" nudges of
/// half a second. VoiceOver and Switch Control get one adjustable element (swipe up or down, or the Switch Control
/// adjust menu) whose value is the spoken time; the visible buttons are 44 pt. At the largest text sizes the time
/// moves above the buttons so it is never clipped.
struct ClipTimeControl: View {
    let edge: NativeExportModel.Edge
    let ms: Int
    let canMoveEarlier: Bool
    let canMoveLater: Bool
    let onNudge: (Int) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.x2) {
                step(earlier: true)
                readout.frame(maxWidth: .infinity)
                step(earlier: false)
            }
            VStack(alignment: .leading, spacing: Space.x1) {
                readout
                HStack(spacing: Space.x2) {
                    step(earlier: true)
                    step(earlier: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Space.x1)
        .background(Color.jovra(.surfaceSunken), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: JovraFormat.spokenClipTime(ms: ms)))
        .accessibilityHint(Text("Swipe up or down to move it by half a second.", tableName: "Export"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: if canMoveLater { onNudge(NativeExportModel.nudgeMs) }
            case .decrement: if canMoveEarlier { onNudge(-NativeExportModel.nudgeMs) }
            @unknown default: break
            }
        }
        .accessibilityIdentifier(edge == .start ? "export.from" : "export.to")
    }

    private var title: String {
        edge == .start ? String(localized: "Start", table: "Export") : String(localized: "End", table: "Export")
    }

    private var readout: some View {
        VStack(spacing: Space.half) {
            Text(verbatim: title)
                .font(.jovraLabel)
                .foregroundStyle(.jovra(.textSecondary))
            Text(verbatim: JovraFormat.clipTime(ms: ms))
                .font(.jovraMetricCompact)
                .foregroundStyle(.jovra(.textPrimary))
                .fixedSize()
        }
    }

    private func step(earlier: Bool) -> some View {
        let enabled = earlier ? canMoveEarlier : canMoveLater
        return Button {
            onNudge(earlier ? -NativeExportModel.nudgeMs : NativeExportModel.nudgeMs)
        } label: {
            // The glyph stops growing at xxxLarge so it stays inside its 44 pt circle; the time beside it keeps
            // growing to AX5.
            Image(systemName: earlier ? "minus" : "plus")
                .font(.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                .background(Color.jovra(.surface), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.jovra(enabled ? .textPrimary : .textSecondary))
        .disabled(!enabled)
    }
}
