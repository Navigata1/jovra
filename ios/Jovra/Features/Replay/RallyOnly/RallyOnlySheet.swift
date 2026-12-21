import JovraCore
import SwiftUI

/// Rally-only clips and timing (N7, user stories 194–195): the pre-roll and post-roll for this session in 0.5 s
/// steps, and the clips with a tick each to keep or leave out. A clip's own timing opens under it, so one point can
/// start earlier or run on longer without changing the rest. Every change is saved in the session at once.
/// Named apart from Replay's "Rallies" card (rally finding by sound, T34), which lists heard rallies, not clips.
struct RallyOnlySheet: View {
    var model: RallyOnlyModel
    /// The clip whose own timing is open; one at a time keeps the list short.
    @State private var timingClipID: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x3) {
                    if let summary = model.summary {
                        timing(summary)
                        clips(summary)
                    } else {
                        note(RallyOnlyText.unavailable)
                    }
                }
                .padding(.horizontal, Space.x2)
                .padding(.bottom, Space.x4)
            }
            .accessibilityIdentifier("rallyOnly.sheetScroll")
        }
        .background(Color.jovra(.background))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.container")
    }

    /// The sheet's own title row with a Done button drawn in JOVRA's tokens: the system toolbar's glass button
    /// fails the contrast audit in dark mode.
    private var header: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x1))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.x2))
        return layout {
            Text("Clips and timing", tableName: "Replay.RallyOnly")
                .font(.headline)
                .foregroundStyle(.jovra(.textPrimary))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Button(String(localized: "Done", table: "Replay.RallyOnly")) { dismiss() }
                .buttonStyle(JovraButtonStyle(kind: .secondary, size: .compact))
                .accessibilityIdentifier("rallyOnly.done")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.x3)
        .padding(.top, Space.x3)
        .padding(.bottom, Space.x1)
    }

    private func sectionTitle(_ text: Text) -> some View {
        text
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.jovra(.textSecondary))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, Space.x1)
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.footnote)
            .foregroundStyle(.jovra(.textSecondary))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Space.x1)
    }

    // MARK: Timing

    private func timing(_ summary: RallyOnlySummary) -> some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            sectionTitle(Text("Timing", tableName: "Replay.RallyOnly"))
                .accessibilityIdentifier("rallyOnly.sheetTop")
            VStack(alignment: .leading, spacing: Space.x2) {
                RallyOnlyRollRow(title: String(localized: "Before each point", table: "Replay.RallyOnly"),
                                 valueMs: summary.preRollMs, identifier: "rallyOnly.preRoll") { value in
                    Task { await model.setRolls(preRollMs: value, postRollMs: summary.postRollMs) }
                }
                Divider().overlay(Color.jovra(.separator))
                RallyOnlyRollRow(title: String(localized: "After each point", table: "Replay.RallyOnly"),
                                 valueMs: summary.postRollMs, identifier: "rallyOnly.postRoll") { value in
                    Task { await model.setRolls(preRollMs: summary.preRollMs, postRollMs: value) }
                }
            }
            .jovraCard()
            note(String(localized: "Saved with this session. Changing it never edits the video.", table: "Replay.RallyOnly"))
        }
    }

    // MARK: Clips

    private func clips(_ summary: RallyOnlySummary) -> some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            sectionTitle(Text("Clips", tableName: "Replay.RallyOnly"))
            // Only the choices that would change something: a disabled pair reads as two dead buttons.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.x2) { selection(summary) }
                VStack(alignment: .leading, spacing: Space.x1) { selection(summary) }
            }
            .padding(.vertical, Space.half)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(summary.clips) { clip in
                    clipRow(clip)
                    if clip.id != summary.clips.last?.id { Divider().overlay(Color.jovra(.separator)) }
                }
            }
            .jovraCard(padding: Space.x1)
            note(String(localized: "A clip left out stays in the session and in all footage.", table: "Replay.RallyOnly"))
            note(String(localized: "Open a clip's timing to give that point its own before and after, up to 10 seconds.",
                        table: "Replay.RallyOnly"))
        }
    }

    private func clipRow(_ clip: RallyOnlyClip) -> some View {
        let isOpen = timingClipID == clip.id
        return VStack(alignment: .leading, spacing: 0) {
            // Side by side at ordinary sizes; at accessibility sizes the timing button sits under the clip, so the
            // clip's name keeps the row's whole width to wrap in.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .center, spacing: Space.x1))
            layout {
                inclusionButton(clip)
                timingButton(clip, isOpen: isOpen)
            }
            if isOpen { clipTiming(clip) }
        }
    }

    private func timingButton(_ clip: RallyOnlyClip, isOpen: Bool) -> some View {
        Button {
            timingClipID = isOpen ? nil : clip.id
        } label: {
            Image(systemName: isOpen ? "chevron.up" : "slider.horizontal.3")
                .font(.body.weight(.semibold))
                .foregroundStyle(.jovra(.textPrimary))
                .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
                .background(Circle().fill(Color.jovra(isOpen ? .surfaceSunken : .surface)))
                .overlay { Circle().strokeBorder(Color.jovra(.separator), lineWidth: 1) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.leading, dynamicTypeSize.isAccessibilitySize ? Space.x1 : 0)
        .padding(.bottom, dynamicTypeSize.isAccessibilitySize ? Space.x1 : 0)
        .accessibilityLabel(Text(verbatim: RallyOnlyText.clipTiming(clip)))
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(RallyOnlyText.clipTiming(clip), systemImage: "slider.horizontal.3") }
        .accessibilityIdentifier("rallyOnly.clip.\(clip.id).timing")
    }

    /// One clip's own pre-roll and post-roll, 0–10 s (session.schema.json `rollMs`) in 0.5 s steps.
    private func clipTiming(_ clip: RallyOnlyClip) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            RallyOnlyRollRow(title: RallyOnlyText.clipRollTitle(clip, after: false), valueMs: clip.preRollMs,
                             maxMs: RallyRolls.maxClipRollMs, identifier: "rallyOnly.clip.\(clip.id).preRoll") { value in
                Task { await model.setClipRolls(clip.id, preRollMs: value, postRollMs: nil) }
            }
            RallyOnlyRollRow(title: RallyOnlyText.clipRollTitle(clip, after: true), valueMs: clip.postRollMs,
                             maxMs: RallyRolls.maxClipRollMs, identifier: "rallyOnly.clip.\(clip.id).postRoll") { value in
                Task { await model.setClipRolls(clip.id, preRollMs: nil, postRollMs: value) }
            }
        }
        .padding(Space.x2)
        .overlay {
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .strokeBorder(Color.jovra(.separator), lineWidth: 1)
        }
        .padding(.horizontal, Space.x1)
        .padding(.bottom, Space.x1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rallyOnly.clip.\(clip.id).rolls")
    }

    private func inclusionButton(_ clip: RallyOnlyClip) -> some View {
        Button {
            Task { await model.setIncluded([clip.id], !clip.isIncluded) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.x2) {
                Image(systemName: clip.isIncluded ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(.jovra(clip.isIncluded ? .accentInk : .textSecondary))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.half) {
                    Text(verbatim: RallyOnlyText.title(clip))
                        .foregroundStyle(.jovra(.textPrimary))
                    Text(verbatim: RallyOnlyText.detail(clip))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.jovra(.textSecondary))
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.x1)
            .padding(.vertical, Space.x1)
            .frame(minHeight: HitTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(clip.isIncluded ? .isSelected : [])
        .accessibilityIdentifier("rallyOnly.clip.\(clip.id)")
    }

    @ViewBuilder private func selection(_ summary: RallyOnlySummary) -> some View {
        if !summary.clips.allSatisfy(\.isIncluded) { selectAll(summary) }
        if summary.clips.contains(where: \.isIncluded) { selectNone(summary) }
    }

    private func selectAll(_ summary: RallyOnlySummary) -> some View {
        Button(String(localized: "Select all", table: "Replay.RallyOnly")) {
            Task { await model.setIncluded(summary.clips.filter { !$0.isIncluded }.map(\.id), true) }
        }
        .buttonStyle(JovraButtonStyle(kind: .secondary, size: .compact))
        .accessibilityIdentifier("rallyOnly.selectAll")
    }

    private func selectNone(_ summary: RallyOnlySummary) -> some View {
        Button(String(localized: "Select none", table: "Replay.RallyOnly")) {
            Task { await model.setIncluded(summary.clips.filter(\.isIncluded).map(\.id), false) }
        }
        .buttonStyle(JovraButtonStyle(kind: .secondary, size: .compact))
        .accessibilityIdentifier("rallyOnly.selectNone")
    }
}

/// A pre-roll or post-roll: its value and buttons that change it by half a second, from 0 to `maxMs`. VoiceOver reads
/// each button with the roll it changes and its value ("After each point, longer, 2.5s").
struct RallyOnlyRollRow: View {
    var title: String
    var valueMs: Int
    /// 5 s for the session (Playback settings), 10 s for one clip.
    var maxMs: Int = RallyRolls.maxSessionRollMs
    var identifier: String
    var onChange: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static let stepMs = RallyRolls.sessionRollStepMs

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x1))
            : AnyLayout(HStackLayout(spacing: Space.x2))
        layout {
            VStack(alignment: .leading, spacing: Space.half) {
                Text(verbatim: title).foregroundStyle(.jovra(.textPrimary))
                Text(verbatim: RallyOnlyText.roll(valueMs))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.jovra(.textPrimary))
                    .accessibilityIdentifier("\(identifier).value")
            }
            .fixedSize(horizontal: false, vertical: true)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            HStack(spacing: Space.x1) {
                stepButton(-Self.stepMs, symbol: "minus",
                           label: String(localized: "\(title), shorter", table: "Replay.RallyOnly",
                                         comment: "VoiceOver: shortens a roll by half a second, e.g. After each point, shorter"))
                stepButton(Self.stepMs, symbol: "plus",
                           label: String(localized: "\(title), longer", table: "Replay.RallyOnly",
                                         comment: "VoiceOver: lengthens a roll by half a second, e.g. After each point, longer"))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private func stepButton(_ delta: Int, symbol: String, label: String) -> some View {
        let next = valueMs + delta
        return Button { onChange(next) } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
                .background(Circle().fill(Color.jovra(.surfaceSunken)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.jovra(.textPrimary))
        .disabled(next < 0 || next > maxMs)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(Text(verbatim: RallyOnlyText.roll(valueMs)))
        .accessibilityIdentifier(delta > 0 ? "\(identifier).longer" : "\(identifier).shorter")
    }
}
