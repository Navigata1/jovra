import Foundation

/// T33: rally-only playback's settings, saved from Replay (N7, story 195). Each edit loads, changes and writes the
/// document on the store's actor without suspending, so a point edit made meanwhile is never replaced by an older
/// copy. Only `rallyPlayback` changes (and the schema version, as on every store write); a refused edit writes nothing.
public extension SessionStore {
    /// The session's pre-roll and post-roll: 0–5 s in 0.5 s steps.
    @discardableResult
    func setRallyRolls(preRollMs: Int, postRollMs: Int, for id: String) throws -> SessionDocument {
        try persistRallyPlayback(load(id).settingRallyRolls(preRollMs: preRollMs, postRollMs: postRollMs), for: id)
    }

    /// One clip's own rolls (0–10 s); nil leaves that side as it was.
    @discardableResult
    func setRallyClipRolls(targetId: String, preRollMs: Int?, postRollMs: Int?, for id: String) throws -> SessionDocument {
        try persistRallyPlayback(load(id).settingClipRolls(targetId: targetId, preRollMs: preRollMs, postRollMs: postRollMs), for: id)
    }

    /// Leaves clips out of rally-only playback and exports, or puts them back. A clip put back with no rolls of its
    /// own keeps no entry, so "Select all" never fills the document with empty ones.
    @discardableResult
    func setRallyClipsExcluded(_ targetIds: [String], excluded: Bool, for id: String) throws -> SessionDocument {
        var edited = try load(id)
        for targetId in targetIds {
            edited = try edited.settingClipExcluded(targetId: targetId, excluded)
        }
        if !excluded, var playback = edited.rallyPlayback {
            let kept = (playback.clips ?? []).filter { $0.excluded != nil || $0.preRollMs != nil || $0.postRollMs != nil }
            playback.clips = kept.isEmpty ? nil : kept
            edited.rallyPlayback = playback
        }
        return try persistRallyPlayback(edited, for: id)
    }

    /// Writes the edited document as the store keeps it (migrated to the current schema) and returns that copy.
    private func persistRallyPlayback(_ edited: SessionDocument, for id: String) throws -> SessionDocument {
        let persisted = try migrate(edited)
        try write(persisted, to: folder(id), upgradeVersion: false)
        return persisted
    }
}
