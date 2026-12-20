import JovraCore

/// The timeline's skipped-time decoration while rally-only playback is on (N7): a muted band over each stretch it
/// skips and a "+0:42" chip that plays the stretch once. Chips nearest the playhead win the room on the row; the
/// one playing reads "Showing 0:42" and always keeps its place.
struct RallyOnlySkipChips: ReplayTimelineDecoration {
    var model: @MainActor (SessionID) -> RallyOnlyModel? = { RallyOnlyModels.existing(for: $0) }

    func items(for context: ReplayContext, durationMs: Int) -> [ReplayTimelineDecorationItem] {
        guard let model = model(context.session), model.isOn, let plan = model.plan else { return [] }
        let playhead = Int(context.time.value)
        var items: [ReplayTimelineDecorationItem] = []
        for gap in plan.gaps {
            let showing = model.showing == gap.range
            let key = "\(gap.range.fromMs)-\(gap.range.toMs)"
            items.append(.init(id: "rallyOnly.skipped.\(key)", kind: .skipped, startMs: gap.range.fromMs,
                               endMs: gap.range.toMs, isActive: showing))
            let distance = playhead < gap.range.fromMs ? gap.range.fromMs - playhead
                : playhead >= gap.range.toMs ? playhead - gap.range.toMs : 0
            items.append(.init(id: "rallyOnly.chip.\(key)", kind: .chip(RallyOnlyText.chip(gap, showing: showing)),
                               startMs: gap.range.fromMs, endMs: gap.range.toMs,
                               accessibilityLabel: RallyOnlyText.spokenChip(gap, showing: showing),
                               action: .init(id: key) { [weak model] in model?.show(gap) },
                               isActive: showing, priority: showing ? -1 : distance))
        }
        return items
    }
}
