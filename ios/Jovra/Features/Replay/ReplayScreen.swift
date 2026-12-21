import AVFoundation
import JovraCore
import JovraMedia
import SwiftUI

/// S10 Smart replay and point correction (reference 10): the video with the scoreboard from the fold, the event
/// timeline, T14's jog strip and transport, filter chips and the current point card with one-tap winner correction.
/// Later tickets extend it through `Extensions/` (transport slot, timeline decorations, video overlay, toolbar
/// presenters, sections) and never edit this file.
struct ReplayScreen: View {
    nonisolated static let isPlaceholder = false
    var request: ReplayRequest
    @Environment(AppRouter.self) private var router
    @Environment(\.localCaptureLibrary) private var library
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var playback = ReplayPlaybackModel()
    @State private var review = ReviewedPointModel()
    @State private var filter: ReplayPointFilter
    @State private var manualPlayheadMs = 0
    @State private var sessionSeek: Task<Void, Never>?
    @State private var zoom = VideoZoom()
    @State private var showsPointCaptions = false
    @State private var showsCaptionTrack = false
    @State private var wideWindow = false
    @State private var isFullScreen = false
    @State private var toasts = ToastCenter()

    init(request: ReplayRequest) {
        self.request = request
        _filter = State(initialValue: ReplayPointFilter(request.filter))
    }

    // An unfolded phone or an iPad can have a wide window while retaining regular vertical size.
    private var usesLandscapeLayout: Bool { verticalSizeClass == .compact || wideWindow }

    var body: some View {
        Group {
            if usesLandscapeLayout {
                landscape
            } else {
                portrait
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("replay.session.\(request.session.rawValue)")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // The keyboard changes the scroll viewport, but must not replace the layout and its active point editor.
            Color.clear
                .onGeometryChange(for: Bool.self) { geometry in
                    geometry.size.width > geometry.size.height
                        && geometry.size.width >= 2 * (Self.landscapePanelWidth + Space.screenMargin)
                } action: { wideWindow = $0 }
                .ignoresSafeArea(.keyboard)
        }
        .font(.jovraBody)
        .foregroundStyle(.jovra(.textPrimary))
        .background(Color.jovra(.background).ignoresSafeArea())
        .playbackSoundNotice(isPlayingWithoutSound: playback.controller?.isPlayingWithoutSound == true)
        .toastHost(toasts)
        .overlay {
            if horizontalSizeClass == .regular,
               case .clipExport(let session, _)? = router.sheet, session == request.session {
                // Text behind the centered export sheet is outside its accessibility tree.
                Color.jovra(.background).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .task(id: request) { await open() }
        .onChange(of: review.recalculation) { _, message in
            guard let message else { return }
            toasts.show(message)
            review.clearRecalculation()
        }
        .onChange(of: showsCaptionTrack) { _, isOn in
            playback.setCaptionsEnabled(isOn)
        }
        .onDisappear { sessionSeek?.cancel(); playback.close() }
    }

    // MARK: Layouts

    private var portrait: some View {
        VStack(spacing: 0) {
            topBar.padding(.horizontal, Space.screenMargin - Space.half).padding(.vertical, Space.x1)
            ScrollView {
                ReadableColumn {
                    VStack(alignment: .leading, spacing: Space.x2) {
                        titleBlock
                        content
                    }
                    .padding(.horizontal, Space.screenMargin)
                    .padding(.bottom, Space.x4)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("replay.scroll")
        }
    }

    /// screens.md S10 "Landscape": the video fills the height on the leading side; a trailing 300 pt panel holds the
    /// timeline, jog strip, transport and the point card; the full-screen toggle hides the panel.
    private var landscape: some View {
        HStack(alignment: .top, spacing: Space.x2) {
            VStack(spacing: Space.x1) {
                if isFullScreen { topBar }
                surface.frame(maxHeight: .infinity, alignment: .center)
            }
            if !isFullScreen {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.x2) {
                        topBar
                        titleBlock
                        controls
                    }
                    .padding(.top, Space.x1)
                    .padding(.bottom, Space.x4)
                    .padding(.trailing, Space.screenMargin)
                }
                .frame(width: Self.landscapePanelWidth + Space.screenMargin)
                .accessibilityIdentifier("replay.scroll")
            }
        }
        .padding(.leading, Space.screenMargin)
    }

    nonisolated private static let landscapePanelWidth: CGFloat = 300

    private var topBar: some View {
        HStack(spacing: Space.x1) {
            CloseControl(label: String(localized: "Close replay", table: "Replay"), identifier: "replay.close") {
                playback.close(); router.dismissFullScreen()
            }
            if !usesLandscapeLayout { JovraLockup(height: 28).accessibilityHidden(true) }
            Spacer(minLength: Space.x1)
            moreMenu
        }
    }

    /// The large title and subtitle belong to regular height; short height keeps a headline (screens.md S10 §1).
    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: Space.half) {
            Group {
                if usesLandscapeLayout {
                    Text("Match replay", tableName: "Replay").font(.jovraHeadline)
                } else {
                    Text("Match replay", tableName: "Replay").jovraDisplayTitle()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("screen.title")
            if !usesLandscapeLayout {
                Text("Review. Learn. Play better.", tableName: "Replay")
                    .font(.jovraSubtitle)
                    .foregroundStyle(.jovra(.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if case .unavailable = library {
            Text("Local library unavailable. Reopen JOVRA to try again.", tableName: "Replay")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("replay.error")
        } else if playback.state == .sessionUnavailable {
            Text("Couldn't open the session. Try again.", tableName: "Replay")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("replay.error")
        } else {
            surface
            controls
        }
    }

    // MARK: Video

    @ViewBuilder private var surface: some View {
        if let content = surfaceContent {
            let board = scoreboard
            VideoSurface(content: content, zoom: $zoom) {
                if let board { ScoreboardOverlay(state: board) }
            } topTrailing: {
                if playback.isSample {
                    Group {
                        // Beside the score on compact screens, offer only the whole-word badge.
                        // The rejected long caption can still clip during Dynamic Type audits.
                        if horizontalSizeClass == .compact && board != nil {
                            SampleBadge(size: .small, onForest: true)
                        } else {
                            ViewThatFits(in: .horizontal) {
                                SampleBadge.video.fixedSize(horizontal: true, vertical: false)
                                SampleBadge(size: .small, onForest: true)
                            }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Sample video (synthetic)", tableName: "DesignSystem.Video"))
                    .accessibilityIdentifier("replay.sample")
                }
            } bottomBar: {
                videoBar
            }
            .overlay { ReplayVideoOverlay(context: context) }
            .overlay { if playback.isSample && playback.state == .ready { burnedInSampleLabel } }
        } else {
            VStack(alignment: .leading, spacing: Space.x1) {
                if playback.isSample { SampleBadge().accessibilityIdentifier("replay.sample") }
                if playback.state == .gap {
                    StateCard(symbol: "pause.rectangle", title: String(localized: "Recording gap", table: "Replay"),
                              message: String(localized: "No recording segment covers this time. Choose another time or segment to continue.", table: "Replay"))
                } else {
                    StateCard(symbol: "pause.circle", title: String(localized: "Opening cancelled", table: "Replay"),
                              message: String(localized: "Choose a time or segment to reopen the video.", table: "Replay"))
                }
            }
            .accessibilityIdentifier(playback.state == .gap ? "replay.recordingGap" : "replay.openCancelled")
        }
    }

    /// The synthetic sample video carries "Sample video (synthetic)" in its own pixels, top left (T11's label region:
    /// 288 × 20 of 640 × 360). This element names that text for VoiceOver and the accessibility audit; it draws nothing.
    private var burnedInSampleLabel: some View {
        GeometryReader { proxy in
            let pictureHeight = proxy.size.width * 9 / 16
            Color.clear
                .frame(width: proxy.size.width * 288 / 640, height: pictureHeight * 20 / 360)
                .offset(y: proxy.size.height - pictureHeight)
                .accessibilityElement()
                .accessibilityLabel(Text("Sample video (synthetic)", tableName: "Replay"))
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("replay.sample.burnedIn")
        }
        .allowsHitTesting(false)
    }

    private var surfaceContent: VideoSurfaceContent? {
        switch playback.state {
        case .loading: return .loading(poster: nil)
        case .ready:
            if let player = playback.fallbackPlayer { return .player(player, still: nil) }
            guard let controller = playback.controller else { return .loading(poster: nil) }
            return .player(controller.player, still: controller.still?.image)
        case .gap, .cancelled: return nil
        case .missing(let archived):
            return .missing(title: String(localized: "Video missing", table: "Replay"),
                            message: archived
                                ? String(localized: "The original is in your archive, not on this iPhone. Points and the timeline still work.", table: "Replay")
                                : String(localized: "The original isn't on this iPhone. Points and the timeline still work.", table: "Replay"),
                            action: nil)
        case .failed, .sessionUnavailable:
            return .failed(title: String(localized: "Couldn't play this video", table: "Replay"),
                           message: String(localized: "The file is on this iPhone but can't be played here. Points and the timeline still work.", table: "Replay"))
        }
    }

    private var videoBar: some View {
        VStack(alignment: .leading, spacing: Space.half) {
            if showsPointCaptions, let current = currentPoint {
                Text(verbatim: current.title + " · " + current.detail)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.jovra(.textOnEditorial))
                    .fixedSize(horizontal: false, vertical: true)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityIdentifier("replay.pointCaption")
            }
            HStack(spacing: Space.x1) {
                Text(verbatim: ReplayTimeReadout.text(playheadMs: playheadMs, durationMs: durationMs))
                    .font(.jovraCaption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.jovra(.textOnEditorial))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityLabel(Text("Playhead \(ReplayTimeReadout.text(playheadMs: playheadMs, durationMs: durationMs))", tableName: "Replay"))
                    .accessibilityIdentifier("replay.videoTime")
                Spacer(minLength: 0)
                if usesLandscapeLayout {
                    Button { isFullScreen.toggle() } label: {
                        Image(systemName: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.jovra(.textOnEditorial))
                            .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isFullScreen ? Text("Show controls", tableName: "Replay") : Text("Full screen", tableName: "Replay"))
                    .accessibilityIdentifier("replay.fullScreen")
                }
            }
            .frame(minHeight: HitTarget.minimum)
        }
        .padding(.horizontal, Space.x1)
    }

    // MARK: Controls

    @ViewBuilder private var controls: some View {
        VStack(alignment: .leading, spacing: 0) {
            EventTimeline(points: timelinePoints, rotorPoints: index?.points, marks: marks, current: currentPoint, playheadMs: playheadMs,
                          durationMs: durationMs,
                          decorations: ReplayTimelineDecorations.items(for: context, durationMs: durationMs),
                          onScrub: scrub(toMs:), onScrubEnded: finishScrub(atMs:), onSelectPoint: select)
            HStack {
                ReplayTimeReadout(playheadMs: playheadMs, durationMs: durationMs)
                Spacer(minLength: 0)
            }
            .padding(.top, Space.half)
            if let controller = playback.controller {
                Spacer().frame(height: VideoMetrics.timelineToJogGap)
                jog(controller)
                Spacer().frame(height: usesLandscapeLayout ? Space.x2 : Space.x3)
                TransportBar(isPlaying: controller.isPlaying, rate: controller.rate, canPlaySlow: controller.canPlaySlowForward,
                             timeText: ReadoutFormat.time(seconds: controller.frameRate.seconds(atFrame: controller.currentFrame)),
                             onRate: { controller.setRate($0) },
                             onStep: { count in Task { await controller.step(byCount: count) } },
                             onPlayPause: { controller.togglePlayPause() }) {
                    ReplayTransportSlot(context: context, playback: playback)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("transport")
            }
            if let player = playback.fallbackPlayer { fallbackTransport(player).padding(.top, Space.x2) }
            if playback.segments.count > 1 { segmentPicker.padding(.top, Space.x2) }
            ReplaySections(context: context, seek: seekSession(to:))
            filterChips.padding(.top, Space.x3)
            pointSection.padding(.top, Space.x2)
            if review.document != nil {
                TimedPointReview(review: review, onSelect: { id in
                    if let point = index?.points.first(where: { $0.id == id }) { select(point) }
                }, onCorrect: { side in
                    if let point = index?.points.first(where: { $0.id == review.selectedID }) {
                        decide(point, winner: side)
                    }
                }, onExport: { present(.clipExport(request.session, nil)) })
                .padding(.top, Space.x2)
            }
        }
    }

    private func jog(_ controller: PlaybackController) -> some View {
        VStack(alignment: .trailing, spacing: Space.x1) {
            JogStrip(frame: controller.currentFrame, frameCount: controller.frameCount,
                     framesPerSecond: Int(controller.frameRate.framesPerSecond.rounded()),
                     timeText: ReadoutFormat.time(seconds: controller.frameRate.seconds(atFrame: controller.currentFrame)),
                     onScrub: { controller.scrub(toFrame: $0) },
                     onScrubEnded: { frame in Task { await controller.endScrub(atFrame: frame) } },
                     onStep: { count in Task { await controller.step(byCount: count) } })
            FrameReadout(readout: controller.readout)
        }
    }

    /// Plain play and pause for a variable-frame-rate source; frame stepping needs a constant rate.
    private func fallbackTransport(_ player: AVPlayer) -> some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            HStack(spacing: Space.x1) {
                Button(String(localized: "Play", table: "Replay")) { player.play() }
                    .buttonStyle(JovraButtonStyle(kind: .primary, fullWidth: true))
                    .accessibilityIdentifier("replay.play")
                Button(String(localized: "Pause", table: "Replay")) { player.pause() }
                    .buttonStyle(JovraButtonStyle(kind: .secondary, fullWidth: true))
                    .accessibilityIdentifier("replay.pause")
            }
            Text("Exact frame stepping is unavailable for this source. Video still plays.", tableName: "Replay")
                .font(.jovraCaption)
                .foregroundStyle(.jovra(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var segmentPicker: some View {
        VStack(alignment: .leading, spacing: Space.half) {
            Picker(String(localized: "Recording segment", table: "Replay"), selection: Binding(
                get: { playback.selectedSegmentID ?? "" },
                set: { id in Task { await playback.selectSegment(id) } })) {
                Text("No segment selected", tableName: "Replay").tag("").disabled(true)
                ForEach(Array(playback.segments.enumerated()), id: \.element.id) { offset, segment in
                    Text("Segment \(JovraFormat.count(offset + 1))", tableName: "Replay").tag(segment.id)
                }
            }
            .pickerStyle(.menu)
            .frame(minHeight: HitTarget.minimum)
            .accessibilityIdentifier("replay.segmentPicker")
            .disabled(playback.isWorking)
            Text("Segments play separately; recording gaps are preserved.", tableName: "Replay")
                .font(.jovraCaption)
                .foregroundStyle(.jovra(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The filter chips wrap onto as many rows as they need, so none is ever cut by the screen's edge and every
    /// one stays readable at the largest text sizes.
    private var filterChips: some View {
        ChipFlowLayout(spacing: Space.x1) {
            ForEach(ReplayPointFilter.allCases) { option in
                let selected = option == filter
                Button { filter = option } label: {
                    Text(verbatim: option.title)
                        .font(.jovraLabel)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Space.x2)
                        .padding(.vertical, Space.x1)
                        .frame(minHeight: HitTarget.minimum)
                        .foregroundStyle(.jovra(selected ? .onPrimaryFill : .textPrimary))
                        .background(selected ? Color.jovra(.primaryFill) : Color.jovra(.surfaceSunken), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("replay.filter." + option.rawValue)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Filter points", tableName: "Replay"))
    }

    @ViewBuilder private var pointSection: some View {
        let names = (a: index?.nameA ?? String(localized: "Player A", table: "Replay"),
                     b: index?.nameB ?? String(localized: "Player B", table: "Replay"))
        VStack(alignment: .leading, spacing: Space.x2) {
            if let index, !index.points.isEmpty, timelinePoints.isEmpty {
                filterEmpty
            }
            if let current = currentPoint {
                PointCard(point: current, nameA: names.a, nameB: names.b, isSample: playback.isSample,
                          isWorking: review.isWorking,
                          onWinner: { side in decide(current, winner: side) },
                          onEdit: editPoint(current),
                          onSaveClip: { present(.clipExport(request.session, PointID(rawValue: current.id))) })
            }
            if canMarkPoint {
                MarkPointCard(isEmpty: (index?.points.isEmpty ?? true), nameA: names.a, nameB: names.b,
                              isWorking: review.isWorking) { side in
                    Task { await review.appendPoint(endingAt: playheadMs, winner: side) }
                }
            }
            if let error = review.error {
                Text(verbatim: error).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("review.error")
            }
        }
    }

    private var filterEmpty: some View {
        VStack(alignment: .leading, spacing: Space.half) {
            Text(verbatim: filter.emptyTitle)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: filter.emptyMessage)
                .foregroundStyle(.jovra(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.x2)
        .background(Color.jovra(.surfaceSunken), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("replay.filter.empty")
    }

    // MARK: Menu

    private var moreMenu: some View {
        Menu {
            ForEach(Array(ReplayToolbarPresenters.available(in: context, availability: router.availability).enumerated()),
                    id: \.offset) { _, presenter in
                Button {
                    playback.pause()
                    presenter.present(context, router: router)
                } label: {
                    Label(presenter.title, systemImage: presenter.symbol)
                    if let subtitle = presenter.subtitle { Text(verbatim: subtitle) }
                }
                .accessibilityIdentifier("replay.menu." + presenter.id)
            }
            Divider()
            if playback.hasCaptionTrack {
                Toggle(isOn: $showsCaptionTrack) {
                    Label { Text("Captions (CC)", tableName: "Replay") } icon: { Image(systemName: "captions.bubble") }
                }
                .accessibilityIdentifier("replay.menu.captions")
            }
            Toggle(isOn: $showsPointCaptions) {
                Label { Text("Point captions", tableName: "Replay") } icon: { Image(systemName: "text.bubble") }
            }
            .accessibilityIdentifier("replay.menu.pointCaptions")
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.jovra(.textPrimary))
                .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                .background(Color.jovra(.surface), in: Circle())
        }
        .accessibilityLabel(Text("More", tableName: "Replay"))
        .accessibilityIdentifier("replay.more")
    }

    // MARK: Derived state

    private var index: ReplayPointIndex? { review.index }

    private var playheadMs: Int {
        if playback.controller != nil || playback.fallbackPlayer != nil || playback.state == .gap { return playback.currentSessionMs }
        return manualPlayheadMs
    }

    private var durationMs: Int {
        if let duration = playback.sessionDurationMs { return duration }
        if let controller = playback.controller {
            return playback.sessionOffsetMs + Int((controller.frameRate.seconds(atFrame: controller.frameCount) * 1_000).rounded())
        }
        if let fallback = playback.fallbackDurationMs { return playback.sessionOffsetMs + fallback }
        return playback.sessionDurationMs ?? review.document?.recording.durationMs ?? index?.points.compactMap(\.endMs).max() ?? 0
    }

    private var currentPoint: ReplayPoint? {
        guard let index else { return nil }
        if let atPlayhead = index.point(atSessionMs: playheadMs), atPlayhead.startMs != nil { return atPlayhead }
        return index.points.first { $0.id == review.selectedID }
    }

    private var timelinePoints: [ReplayPoint] { index?.points(matching: filter) ?? [] }

    private var marks: [Int] { review.document?.marks.map { $0.map(\.tMs) } ?? [] }

    private var scoreboard: ScoreboardState? {
        index?.scoreboard(atSessionMs: playheadMs, selectedPointID: review.selectedID)
    }

    /// Marking a point is offered while the match is still open and the playhead is past the last point.
    private var canMarkPoint: Bool {
        guard let timeline = review.timeline, timeline.match.status == .notStarted || timeline.match.status == .inProgress else {
            return false
        }
        let lastEnd = index?.points.compactMap(\.endMs).max() ?? -1
        return playheadMs > lastEnd
    }

    private var context: ReplayContext {
        ReplayContext(session: request.session, time: ReplayContext.time(sessionMs: playheadMs),
                      point: currentPoint.map { PointID(rawValue: $0.id) }, isSample: playback.isSample)
    }

    // MARK: Actions

    private func open() async {
        sessionSeek?.cancel()
        guard case .ready(let library) = library else { return }
        await playback.open(library: library, session: request.session)
        await review.open(library: library, session: request.session)
        if let requested = request.point,
           let point = index?.points.first(where: { $0.id == requested.rawValue || $0.originID == requested.rawValue }) {
            select(point)
        }
    }

    private func select(_ point: ReplayPoint) {
        review.select(point.id)
        guard let start = point.startMs else { return }
        seekSession(to: start)
    }

    private func scrub(toMs ms: Int) {
        if let controller = playback.controller, let frame = playback.frame(atSessionMs: ms) {
            sessionSeek?.cancel()
            controller.scrub(toFrame: frame)
        } else if playback.fallbackPlayer != nil, inSelectedSegment(ms) {
            playback.seekFallback(toSessionMs: ms)
        } else {
            seekSession(to: ms)
        }
    }

    private func finishScrub(atMs ms: Int) {
        if let controller = playback.controller, let frame = playback.frame(atSessionMs: ms) {
            sessionSeek?.cancel()
            controller.finishScrub(atFrame: frame)
        } else if playback.fallbackPlayer != nil, inSelectedSegment(ms) {
            playback.seekFallback(toSessionMs: ms)
        } else {
            seekSession(to: ms)
        }
    }

    private func inSelectedSegment(_ ms: Int) -> Bool {
        playback.segments.contains { $0.id == playback.selectedSegmentID && ms >= $0.startMs && ms < $0.startMs + $0.durationMs }
    }

    private func seekSession(to ms: Int) {
        manualPlayheadMs = ms
        sessionSeek?.cancel()
        sessionSeek = Task { await playback.seek(toSessionMs: ms) }
    }

    /// An estimated candidate's winner is confirmed in the point editor (the fuller review, ADR-0003); every
    /// other point is corrected in one tap.
    private func decide(_ point: ReplayPoint, winner: Side) {
        if point.isEstimated {
            present(.pointEditor(request.session, PointID(rawValue: point.id)))
        } else {
            Task { await review.correct(pointID: point.id, winner: winner) }
        }
    }

    /// Edit point, while this build offers the point editor (W1-03); nil leaves the button out.
    private func editPoint(_ point: ReplayPoint) -> (() -> Void)? {
        let editor = SheetRoute.pointEditor(request.session, PointID(rawValue: point.id))
        guard router.allows(.sheet(editor)) else { return nil }
        return { present(editor) }
    }

    private func present(_ sheet: SheetRoute) {
        playback.pause()
        router.present(sheet: sheet)
    }
}
