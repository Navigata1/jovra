import JovraCore

/// One row of a session's export list: the record and whether a later correction has made it stale.
public struct ExportHistoryEntry: Sendable, Equatable, Identifiable {
    public let record: SessionExportRecord
    /// The session's log has a later supersede, void or insert than the version this export was made from, so it
    /// reads "Exported before a correction" (common.schema.json, eventLogVersion).
    public let isStale: Bool
    public var id: String { record.id }
}

/// A session's export list, most recently recorded first.
public enum ExportHistory {
    public static func entries(for document: SessionDocument) -> [ExportHistoryEntry] {
        let current = document.match?.log.map(\.seq).max() ?? 0
        return (document.exports ?? []).reversed().map {
            ExportHistoryEntry(record: $0, isStale: $0.status != .failed && $0.eventLogVersion < current)
        }
    }
}
