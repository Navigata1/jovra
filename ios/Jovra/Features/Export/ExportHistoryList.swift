import JovraCore
import JovraMedia
import SwiftUI

/// The session's export list (T36): what was exported, where, from which match-data version, and a flag on every
/// copy made before a later correction, because that copy no longer matches the corrected session.
struct ExportHistoryList: View {
    var entries: [ExportHistoryEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Text("Exports", tableName: "Export").font(.jovraHeadline).accessibilityAddTraits(.isHeader)
            if entries.isEmpty {
                Text("Nothing exported from this session yet.", tableName: "Export")
                    .font(.jovraBody).foregroundStyle(.jovra(.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("export.history.empty")
            } else {
                ForEach(entries) { entry in
                    row(entry)
                    if entry.id != entries.last?.id { Divider() }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .jovraCard(padding: Space.x2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("export.history")
    }

    private func row(_ entry: ExportHistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: Space.half) {
            Text(verbatim: "\(kind(entry.record.kind)) · \(destination(entry.record.destination))")
                .font(.jovraLabel)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail(entry.record))
                .font(.jovraCaption).foregroundStyle(.jovra(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
            if entry.record.status == .failed {
                Label { Text("Didn't finish", tableName: "Export") } icon: { Image(systemName: "xmark.circle") }
                    .font(.jovraCaption).foregroundStyle(.jovra(.attentionInk))
            } else if entry.isStale {
                Label { Text("Exported before a correction", tableName: "Export") } icon: { Image(systemName: "exclamationmark.triangle") }
                    .font(.jovraCaption).foregroundStyle(.jovra(.attentionInk))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("export.history.stale")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("export.history.row")
    }

    private func kind(_ kind: SessionExportRecordKind) -> String {
        switch kind {
        case .clip: String(localized: "Clip", table: "Export")
        case .original: String(localized: "Original video", table: "Export")
        case .sessionData: String(localized: "Session data", table: "Export")
        case .condensedMatch: String(localized: "Condensed match", table: "Export")
        case .highlightReel: String(localized: "Highlight reel", table: "Export")
        case .sharePack: String(localized: "Share Pack", table: "Export")
        }
    }

    private func destination(_ destination: SessionExportRecordDestination?) -> String {
        switch destination {
        case .photos: String(localized: "Photos", table: "Export")
        case .files: String(localized: "Files", table: "Export")
        case .share: String(localized: "Shared", table: "Export")
        case .app, nil: String(localized: "In JOVRA", table: "Export")
        }
    }

    private func detail(_ record: SessionExportRecord) -> String {
        let version = String(localized: "Match-data version \(JovraFormat.count(record.eventLogVersion))", table: "Export")
        guard let date = try? Date(record.createdAt, strategy: .iso8601) else { return version }
        return "\(date.formatted(date: .abbreviated, time: .shortened)) · \(version)"
    }
}
