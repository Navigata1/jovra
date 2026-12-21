import SwiftUI

/// The options every export sheet shares (ticket T36): "Include audio", off by default so court conversations stay
/// private (D5), and a privacy slot below it that later sheets fill (face blur and the junior rules, T39). Clip
/// export passes no privacy options yet.
struct ExportOptions<Privacy: View>: View {
    @Binding var includeAudio: Bool
    @ViewBuilder var privacy: () -> Privacy

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Toggle(isOn: $includeAudio) {
                Label(String(localized: "Include audio", table: "Export"),
                      systemImage: includeAudio ? "checkmark.circle.fill" : "circle")
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .toggleStyle(.button)
            .buttonStyle(.jovraSecondary)
            .accessibilityIdentifier("export.audio")
            Text(includeAudio
                 ? String(localized: "Voices and court sounds will be in the clip.", table: "Export")
                 : String(localized: "Off, so what was said on court stays private.", table: "Export"))
                .font(.jovraCaption)
                .foregroundStyle(.jovra(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("export.audio.note")
            privacy()
        }
    }
}

extension ExportOptions where Privacy == EmptyView {
    init(includeAudio: Binding<Bool>) {
        self.init(includeAudio: includeAudio) { EmptyView() }
    }
}
