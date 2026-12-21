import JovraCore
import JovraMedia
import SwiftUI

/// Foreground export of the point, a range or the whole video (T36). The clip can stay in JOVRA (Create export:
/// clip plus data, acknowledged by the shared store before Done and sharing), go to Photos (add-only, asked for at
/// that moment) or go to Files. Every session can also save its untouched original and export its data, and lists
/// what was exported, flagging copies made before a correction. Background continuation is not built, so leaving
/// JOVRA stops a running save.
struct ClipExportSheet: View {
    nonisolated static let isPlaceholder = false
    var session: SessionID
    var point: PointID?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.localCaptureLibrary) private var library
    @Environment(\.permissionsCenter) private var permissions
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = NativeExportModel(largeClipBytes: NativeExportModel.launchLargeClipBytes)
    private let destinations = ExportDestinations.current

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                // A save to Photos or Files stops when the sheet closes; the in-JOVRA export keeps the sheet open.
                CloseControl(label: String(localized: "Close clip export", table: "Export"), identifier: "sheet.close") { dismiss() }
                    .disabled(model.isWorking)
                Spacer(); JovraLockup(height: 28)
            }.padding(Space.x2)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x2) {
                    Text("Clip export", tableName: "Export").jovraDisplayTitle()
                        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("screen.title")
                    Text("Save a clip, the original video or this session's data.", tableName: "Export")
                        .font(.jovraBody).fixedSize(horizontal: false, vertical: true)
                    if model.document?.sample != nil { SampleBadge() }
                    // While a save runs the sheet shows only its progress and Stop: one save at a time.
                    if model.activity != nil {
                        EmptyView()
                    } else if model.range != nil {
                        controls
                    } else if model.document != nil, !model.hasPlayableOriginal {
                        StateCard(symbol: "video.slash", title: String(localized: "No video to clip", table: "Export"),
                                  message: String(localized: "This session has no saved original video. You can still export its data.", table: "Export"))
                            .accessibilityIdentifier("export.noVideo")
                    }
                    progress
                    if let error = model.error {
                        StateCard(symbol: "exclamationmark.triangle", title: String(localized: "Export unavailable", table: "Export"), message: error)
                            .accessibilityIdentifier("export.error")
                    } else if case .unavailable = library {
                        Text("Local storage is unavailable. Reopen JOVRA to try again.", tableName: "Export")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let notice = model.notice {
                        Label { Text(verbatim: notice).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "checkmark.circle") }
                            .font(.jovraBody).foregroundStyle(.jovra(.textPrimary))
                            .accessibilityElement(children: .combine).accessibilityIdentifier("export.notice")
                    }
                    if let package = model.package { done(package) }
                    if model.document != nil {
                        if model.activity == nil { sessionFiles }
                        ExportHistoryList(entries: model.history)
                    }
                    #if DEBUG
                    ExportDestinationsProbe()
                    #endif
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
        .onDisappear { model.cancelRunningSave(becauseJOVRAClosed: false) }
        .alert(String(localized: "Large clip", table: "Export"), isPresented: Binding(
            get: { model.awaitingLargeClipConfirmation }, set: { if !$0 { model.cancelLargeClip() } })) {
            // Taken now: the alert's binding cancels the question as it closes, before the Task runs.
            Button(largeClipConfirmTitle) { let answer = model.acceptLargeClip(); Task { await model.perform(answer) } }
            Button(String(localized: "Cancel", table: "Export"), role: .cancel) { model.cancelLargeClip() }
        } message: {
            Text(verbatim: largeClipMessage)
        }
        .task(id: session) { if case .ready(let library) = library { await model.open(library: library, session: session, point: point) } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model.cancelRunningSave(becauseJOVRAClosed: true) }
            if phase == .active, !model.isBusy { Task { await model.refreshCurrentVersion() } }
        }
    }

    /// The large-clip question names where the clip is going. Every clip is rendered into the session first, so JOVRA
    /// keeps that copy until it is deleted; Photos or Files store another.
    private var largeClipConfirmTitle: String {
        switch model.pendingLargeClip {
        case .save(.photos): String(localized: "Save to Photos anyway", table: "Export", comment: "Large clip alert: add to Photos anyway")
        case .save: String(localized: "Save to Files anyway", table: "Export", comment: "Large clip alert: save to Files anyway")
        case .keepInJOVRA, nil: String(localized: "Create anyway", table: "Export")
        }
    }

    private var largeClipMessage: String {
        let size = sizeText(model.estimatedBytes ?? 0)
        return switch model.pendingLargeClip {
        case .save(.photos):
            String(localized: "This clip is about \(size). JOVRA keeps its copy until you delete it, and Photos stores another. A shorter range uses less space.", table: "Export", comment: "Large clip alert before Photos; %@ is a file size")
        case .save:
            String(localized: "This clip is about \(size). JOVRA keeps its copy until you delete it, and Files stores another where you choose. A shorter range uses less space.", table: "Export", comment: "Large clip alert before Files; %@ is a file size")
        case .keepInJOVRA, nil:
            String(localized: "This clip is about \(size) and stays in JOVRA until you delete it. A shorter range uses less space.", table: "Export")
        }
    }

    /// Honest progress: the save runs only while JOVRA is open, so the line says so.
    @ViewBuilder private var progress: some View {
        if model.isBusy {
            VStack(alignment: .leading, spacing: Space.x1) {
                ProgressView()
                Text(progressText).font(.jovraBody).fixedSize(horizontal: false, vertical: true)
                if model.activity != nil {
                    Button(String(localized: "Stop", table: "Export")) { model.cancelRunningSave(becauseJOVRAClosed: false) }
                        .buttonStyle(.jovraSecondary).accessibilityIdentifier("export.stop")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .jovraCard(padding: Space.x2)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("export.progress")
        }
    }

    private var progressText: String {
        switch model.activity {
        case .clip(.photos): String(localized: "Saving the clip to Photos. Keep JOVRA open until it's saved.", table: "Export")
        case .clip: String(localized: "Preparing the clip for Files. Keep JOVRA open until it's saved.", table: "Export")
        case .original(.photos): String(localized: "Adding the original to Photos. Keep JOVRA open until it's saved.", table: "Export")
        case .original: String(localized: "Preparing the original for Files. Keep JOVRA open until it's saved.", table: "Export")
        case .data: String(localized: "Preparing the session data. Keep JOVRA open until it's saved.", table: "Export")
        case nil: model.document == nil ? String(localized: "Opening session…", table: "Export") : String(localized: "Preparing files. Keep JOVRA open until they're saved.", table: "Export")
        }
    }

    // MARK: Range

    private var controls: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("Clip", tableName: "Export").font(.jovraHeadline).accessibilityAddTraits(.isHeader)
            FilterPills(options: model.spans, selection: Binding(get: { model.span }, set: { model.choose(span: $0) }),
                        title: spanTitle, identifier: { "export.span.\($0.rawValue)" })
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
            Text("Times count from the start of the recording. A clip can't cross a gap.", tableName: "Export")
                .font(.jovraCaption).foregroundStyle(.jovra(.textSecondary)).fixedSize(horizontal: false, vertical: true)
            ExportOptions(includeAudio: $model.includeAudio)
            clipDestinations
        }.disabled(model.isBusy).jovraCard(padding: Space.x2)
    }

    private func spanTitle(_ span: NativeExportModel.Span) -> String {
        switch span {
        case .point: String(localized: "Point", table: "Export", comment: "Clip span: the point the sheet opened on")
        case .range: String(localized: "Range", table: "Export", comment: "Clip span: a chosen start and end")
        case .whole: String(localized: "Whole video", table: "Export", comment: "Clip span: the whole recorded segment")
        }
    }

    /// Keep in JOVRA (Create export), add to Photos, or save to Files: the player picks where the clip goes.
    private var clipDestinations: some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Button(String(localized: "Create export", table: "Export")) { Task { await model.export() } }
                .buttonStyle(.jovraPrimary).disabled(!model.canExport).accessibilityIdentifier("export.create")
            Text("Keeps the clip and its data in JOVRA, ready to share.", tableName: "Export")
                .font(.jovraCaption).foregroundStyle(.jovra(.textSecondary)).fixedSize(horizontal: false, vertical: true)
            Button { model.saveClip(to: .photos, destinations: destinations, permissions: permissions) } label: {
                Label(String(localized: "Save clip to Photos", table: "Export"), systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.jovraSecondary).disabled(!model.canExport).accessibilityIdentifier("export.clip.photos")
            Button { model.saveClip(to: .files, destinations: destinations, permissions: permissions) } label: {
                Label(String(localized: "Save clip to Files", table: "Export"), systemImage: "folder")
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.jovraSecondary).disabled(!model.canExport).accessibilityIdentifier("export.clip.files")
            Text("JOVRA only adds to Photos. It can't see or change your library.", tableName: "Export")
                .font(.jovraCaption).foregroundStyle(.jovra(.textSecondary)).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("export.photos.note")
        }
    }

    /// On every session: the untouched original and the session's data, each an explicit action.
    private var sessionFiles: some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Text("This session", tableName: "Export").font(.jovraHeadline).accessibilityAddTraits(.isHeader)
            Text("Save original keeps every recorded file exactly as it was captured.", tableName: "Export")
                .font(.jovraCaption).foregroundStyle(.jovra(.textSecondary)).fixedSize(horizontal: false, vertical: true)
            Button { model.saveOriginal(to: .photos, destinations: destinations, permissions: permissions) } label: {
                Label(String(localized: "Save original to Photos", table: "Export"), systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.jovraSecondary).disabled(!model.hasPlayableOriginal).accessibilityIdentifier("export.original.photos")
            Button { model.saveOriginal(to: .files, destinations: destinations, permissions: permissions) } label: {
                Label(String(localized: "Save original to Files", table: "Export"), systemImage: "folder")
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.jovraSecondary).disabled(!model.hasPlayableOriginal).accessibilityIdentifier("export.original.files")
            if !model.hasPlayableOriginal {
                Text("No original video is saved for this session.", tableName: "Export")
                    .font(.jovraCaption).foregroundStyle(.jovra(.textSecondary)).fixedSize(horizontal: false, vertical: true)
            }
            Divider().padding(.vertical, Space.half)
            Button { model.exportData(destinations: destinations) } label: {
                Label(String(localized: "Export data", table: "Export"), systemImage: "tablecells")
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.jovraSecondary).accessibilityIdentifier("export.data")
            Text("Session JSON, points CSV and stats CSV, saved to Files. No video.", tableName: "Export")
                .font(.jovraCaption).foregroundStyle(.jovra(.textSecondary)).fixedSize(horizontal: false, vertical: true)
        }
        .disabled(model.isBusy)
        .jovraCard(padding: Space.x2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("export.session")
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
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("export.large.note")
            }
        }

    }

    /// With more than one recorded segment, Whole video means the segment chosen here; a clip can't cross a gap.
    @ViewBuilder private var rangeShortcuts: some View {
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
