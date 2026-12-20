import JovraCore
import JovraMedia
import SwiftUI

/// Foreground local export of one complete segment or a range inside it. Opened from a point's Save clip, it starts
/// on that point with its pre-roll and post-roll. Shared-store ACK precedes Done and native sharing; Photos,
/// background recovery and Share Packs are separate.
struct ClipExportSheet: View {
    nonisolated static let isPlaceholder = false
    var session: SessionID
    var point: PointID?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.localCaptureLibrary) private var library
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = NativeExportModel()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                CloseControl(label: String(localized: "Close clip export", table: "Export"), identifier: "sheet.close") { dismiss() }
                    .disabled(model.isWorking)
                Spacer(); JovraLockup(height: 28)
            }.padding(Space.x2)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x2) {
                    Text("Clip export", tableName: "Export").jovraDisplayTitle()
                        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("screen.title")
                    Text("One clip and your match data, saved on this iPhone.", tableName: "Export")
                        .font(.jovraBody).fixedSize(horizontal: false, vertical: true)
                    if model.document?.sample != nil { SampleBadge() }
                    if model.range != nil {
                        controls
                        Button(String(localized: "Create export", table: "Export")) { Task { await model.export() } }
                            .buttonStyle(.jovraPrimary).disabled(!model.canExport).accessibilityIdentifier("export.create")
                    }
                    if model.isWorking {
                        ProgressView()
                        Text(model.document == nil ? String(localized: "Opening session…", table: "Export") : String(localized: "Preparing files. Keep JOVRA open until they're saved.", table: "Export"))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let error = model.error {
                        StateCard(symbol: "exclamationmark.triangle", title: String(localized: "Export unavailable", table: "Export"), message: error)
                            .accessibilityIdentifier("export.error")
                    } else if case .unavailable = library {
                        Text("Local storage is unavailable. Reopen JOVRA to try again.", tableName: "Export")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let package = model.package { done(package) }
                }.padding(.horizontal, Space.screenMargin).padding(.bottom, Space.x4)
                    .frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
            }.clipped().accessibilityIdentifier("export.scroll")
                .ignoresSafeArea(.container, edges: .bottom)
        }
        .background(Color.jovra(.background).ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.container")
        .presentationSizing(.page)
        .interactiveDismissDisabled(model.isWorking)
        .alert(String(localized: "Large clip", table: "Export"), isPresented: Binding(
            get: { model.awaitingLargeClipConfirmation }, set: { if !$0 { model.cancelLargeClip() } })) {
            Button(String(localized: "Create anyway", table: "Export")) { Task { await model.confirmLargeClip() } }
            Button(String(localized: "Cancel", table: "Export"), role: .cancel) { model.cancelLargeClip() }
        } message: {
            Text("This clip is about \(sizeText(model.estimatedBytes ?? 0)) and stays in JOVRA until you delete it. A shorter range uses less space.", tableName: "Export")
        }
        .task(id: session) { if case .ready(let library) = library { await model.open(library: library, session: session, point: point) } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !model.isWorking { Task { await model.refreshCurrentVersion() } }
        }
    }

    // MARK: Range

    private var controls: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            if let clip = model.pointClip { pointSummary(clip) }
            if let problem = model.pointProblem { pointNotice(problem) }
            if let range = model.range {
                ClipTimeControl(edge: .start, ms: range.fromMs,
                                canMoveEarlier: model.canNudge(.start, by: -NativeExportModel.nudgeMs),
                                canMoveLater: model.canNudge(.start, by: NativeExportModel.nudgeMs)) { model.nudge(.start, by: $0) }
                ClipTimeControl(edge: .end, ms: range.toMs,
                                canMoveEarlier: model.canNudge(.end, by: -NativeExportModel.nudgeMs),
                                canMoveLater: model.canNudge(.end, by: NativeExportModel.nudgeMs)) { model.nudge(.end, by: $0) }
                lengthAndSize(range)
            }
            rangeShortcuts
            Toggle(isOn: $model.includeAudio) {
                Label(String(localized: "Include audio", table: "Export"), systemImage: model.includeAudio ? "checkmark.circle.fill" : "circle")
                    .frame(maxWidth: .infinity, minHeight: 52)
            }.toggleStyle(.button).buttonStyle(.jovraSecondary).accessibilityIdentifier("export.audio")
            Text("Times count from the start of the recording. A clip can't cross a gap.", tableName: "Export")
                .font(.jovraCaption).foregroundStyle(.jovra(.textSecondary)).fixedSize(horizontal: false, vertical: true)
        }.disabled(model.isWorking).jovraCard(padding: Space.x2)
    }

    private func pointSummary(_ clip: PointClip) -> some View {
        let before = clip.pointRange.fromMs - (model.range?.fromMs ?? clip.range.fromMs)
        let after = (model.range?.toMs ?? clip.range.toMs) - clip.pointRange.toMs
        return VStack(alignment: .leading, spacing: Space.half) {
            Text(String(localized: "Point \(JovraFormat.count(clip.number))", table: "Export", comment: "Clip sheet point, e.g. “Point 42”"))
                .font(.jovraHeadline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("export.point.title")
            Text(String(localized: "Played \(JovraFormat.clipTime(ms: clip.pointRange.fromMs)) to \(JovraFormat.clipTime(ms: clip.pointRange.toMs))", table: "Export", comment: "The point's own times on the session clock"))
                .font(.jovraBody)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("export.point.played")
            if before >= 0, after >= 0 {
                Text(String(localized: "The clip adds \(JovraFormat.seconds(ms: before)) before and \(JovraFormat.seconds(ms: after)) after.", table: "Export", comment: "Pre-roll and post-roll actually in the range"))
                    .font(.jovraCaption).foregroundStyle(.jovra(.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("export.point.rolls")
            } else {
                Text("The clip no longer covers the whole point.", tableName: "Export")
                    .font(.jovraCaption).foregroundStyle(.jovra(.attentionInk))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("export.point.rolls")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("export.point")
    }

    private func pointNotice(_ problem: PointClipProblem) -> some View {
        let message = switch problem {
        case .notFound: String(localized: "This point isn't in the session any more, so the whole segment is selected.", table: "Export")
        case .untimed: String(localized: "This point has no saved start and end, so the whole segment is selected.", table: "Export")
        case .outsideRecording: String(localized: "This point isn't inside a saved segment of the video, so the whole segment is selected.", table: "Export")
        }
        return Label { Text(verbatim: message).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "info.circle") }
            .font(.jovraBody)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("export.pointNotice")
    }

    private func lengthAndSize(_ range: MediaRange) -> some View {
        let length = String(localized: "Length \(JovraFormat.clipTime(ms: range.toMs - range.fromMs))", table: "Export", comment: "Clip length, m:ss with tenths")
        let size = model.estimatedBytes.map { String(localized: "About \(sizeText($0))", table: "Export", comment: "Estimated clip size") }
        return VStack(alignment: .leading, spacing: Space.half) {
            Text(verbatim: [length, size].compactMap { $0 }.joined(separator: " · "))
                .font(.jovraLabel)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("export.length")
            if model.isLargeClip {
                Label { Text("Large clip. JOVRA asks before saving it.", tableName: "Export") } icon: { Image(systemName: "exclamationmark.triangle") }
                    .font(.jovraCaption).foregroundStyle(.jovra(.attentionInk))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

    }

    @ViewBuilder private var rangeShortcuts: some View {
        if let clip = model.pointClip, model.range != clip.range {
            Button(String(localized: "Use point range", table: "Export")) { model.usePointRange() }
                .buttonStyle(.jovraSecondary).accessibilityIdentifier("export.usePoint")
        }
        if model.segments.count > 1 {
            Menu {
                Picker(String(localized: "Complete segment", table: "Export"), selection: Binding(
                    get: { model.selectedSegmentID ?? "" }, set: { model.select($0) })) {
                    ForEach(Array(model.segments.enumerated()), id: \.element.id) { index, segment in
                        Text(String(localized: "Segment \(JovraFormat.count(index + 1))", table: "Export")).tag(segment.id)
                    }
                }
            } label: {
                Text(String(localized: "Complete segment · \(JovraFormat.count((model.segments.firstIndex { $0.id == model.selectedSegmentID } ?? 0) + 1))", table: "Export"))
                    .frame(maxWidth: .infinity, minHeight: 52)
            }.buttonStyle(.jovraSecondary)
        }
        if let segment = model.selectedSegment,
           model.range != MediaRange(fromMs: segment.startMs, toMs: segment.startMs + segment.durationMs) {
            Button(String(localized: "Use whole segment", table: "Export")) { model.select(segment.id) }
                .buttonStyle(.jovraSecondary).accessibilityIdentifier("export.wholeSegment")
        }
    }

    private func sizeText(_ bytes: Int) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    // MARK: Done

    private func done(_ package: JovraMedia.LocalExportPackage) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("Saved on this iPhone", tableName: "Export").font(.jovraHeadline).accessibilityIdentifier("export.done")
            Text(String(localized: "Match-data version \(JovraFormat.count(package.eventLogVersion)) · \(JovraFormat.count(package.videoFrames)) decoded frames", table: "Export"))
                .fixedSize(horizontal: false, vertical: true)
            Text(package.includesAudio ? String(localized: "Audio included", table: "Export") : String(localized: "No audio included", table: "Export"))
            if model.isStale == true { Text("Exported before a correction", tableName: "Export") }
            else if model.isStale == nil { Text("Latest correction status is unavailable.", tableName: "Export") }
            Text(verbatim: "clip.mp4 · session.json · points.csv · stats.csv").font(.jovraLabel)
                .fixedSize(horizontal: false, vertical: true)
            ShareLink(items: [package.clip, package.sessionJSON, package.pointsCSV, package.statsCSV]) {
                Label(String(localized: "Share four files", table: "Export"), systemImage: "square.and.arrow.up")
            }.buttonStyle(.jovraPrimary).accessibilityIdentifier("export.share")
        }.jovraCard(padding: Space.x2)
    }
}
