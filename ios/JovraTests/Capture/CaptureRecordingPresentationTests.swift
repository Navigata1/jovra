import JovraCore
import JovraMedia
import SwiftUI
import XCTest
@testable import Jovra

/// The recording phase's words and numbers. Expected strings are the user stories' own examples
/// ("REC 12:46", "Saved through 41:12", "Gap 41:12–41:31 · …", "Recording stopped at 41:12 — Resume?").
final class CaptureRecordingPresentationTests: XCTestCase {
    private let at4112 = 2_472_000   // 41:12
    private let at4131 = 2_491_000   // 41:31

    func testUnverifiedMediaIsDescribedAsPartiallySavedEvenWithGaps() {
        var part = SessionSegment(id: "first", index: 0, file: .init(path: "originals/first.mp4"),
                                  startMs: 0, durationMs: 5267, frameRate: .init(num: 60, den: 1),
                                  width: 1920, height: 1080, codec: .h264, hasAudio: false, finalized: false)
        part.file.bytes = 4096
        var recording = SessionRecording(mode: .camera, segments: [part],
                                         gaps: [.init(startMs: 5267, endMs: 8000, reason: .interruption)],
                                         microphone: .denied, mediaAvailable: true)
        XCTAssertEqual(CaptureRecordingCopy.savedState(recording),
                       "JOVRA recorded video but couldn’t verify the finished file.")
        recording.captureEvents = [.init(tMs: 8000, kind: .lowStorageStop)]
        XCTAssertEqual(CaptureRecordingCopy.automaticStopReason(recording), "Storage full.")
        XCTAssertFalse(CaptureRecordingCopy.verified(recording))
        XCTAssertEqual(CaptureRecordingCopy.stopAnnouncement(recording),
                       "Storage full. JOVRA recorded video but couldn’t verify the finished file.")
        var empty = recording
        empty.segments[0].durationMs = 0
        empty.segments[0].file.bytes = nil
        empty.mediaAvailable = false
        XCTAssertEqual(CaptureRecordingCopy.savedState(empty),
                       "Nothing from this recording was confirmed as saved on this iPhone.")
        var second = part
        second.id = "second"
        second.file = .init(path: "originals/second.mp4")
        second.index = 1
        second.startMs = 8000
        second.finalized = true
        recording.segments.append(second)
        XCTAssertEqual(CaptureRecordingCopy.savedState(recording), "Partially saved. Some video could not be verified.")
        recording.captureEvents = [.init(tMs: 13267, kind: .lowBatteryStop)]
        XCTAssertEqual(CaptureRecordingCopy.automaticStopReason(recording), "Battery almost empty.")
        XCTAssertEqual(CaptureRecordingCopy.stopAnnouncement(recording),
                       "Battery almost empty. Partially saved. Some video could not be verified.")
        part.finalized = true
        recording.segments = [part]
        XCTAssertTrue(CaptureRecordingCopy.savedState(recording).hasPrefix("Saved with gaps"))
        XCTAssertTrue(CaptureRecordingCopy.verified(recording))
        XCTAssertTrue(CaptureRecordingCopy.stopAnnouncement(recording).hasPrefix("Battery almost empty. Saved with gaps"))
        recording.gaps = []
        recording.captureEvents = []
        XCTAssertEqual(CaptureRecordingCopy.stopAnnouncement(recording), "Recording stopped. Video saved on this iPhone.")
    }

    func testTheRecTimerCountsRecordedVideoAndLeavesGapsOut() {
        // 13:05 of session time with a 19 s phone call: 12:46 of video.
        let state = CaptureRecordingState(phase: .recording, sessionTimeMs: 785_000, savedThroughMs: 784_000,
                                          gaps: [SessionGap(startMs: 300_000, endMs: 319_000, reason: .interruption)])
        XCTAssertEqual(state.recordedMs, 766_000)
        XCTAssertEqual(CaptureRecordingCopy.pillText(state), "REC 12:46")
        XCTAssertEqual(CaptureRecordingCopy.pillAccessibilityLabel(state), "Recording, 12 minutes, 46 seconds")
    }

    func testAPausedPillSaysPausedWithoutTheRecordingDot() {
        let state = CaptureRecordingState(phase: .paused, sessionTimeMs: 766_000, savedThroughMs: 766_000)
        XCTAssertTrue(state.isPlayerPause)
        XCTAssertEqual(CaptureRecordingCopy.pillText(state), "Paused 12:46")
        XCTAssertEqual(CaptureRecordingCopy.pillAccessibilityLabel(state), "Paused, 12 minutes, 46 seconds recorded")
    }

    func testAStoppingOrStoppedEngineIsNeverDrawnAsRecording() {
        for phase: CapturePhase in [.stopping, .stopped] {
            let state = CaptureRecordingState(phase: phase, sessionTimeMs: 4_000, savedThroughMs: 4_000)
            XCTAssertEqual(state.pill, .stopped, "\(phase): no REC dot")
            XCTAssertEqual(CaptureRecordingCopy.pillText(state), "Stopped 0:04")
            XCTAssertEqual(CaptureRecordingCopy.pillAccessibilityLabel(state), "Stopped, 4 seconds recorded")
        }
        XCTAssertEqual(CaptureRecordingState(phase: .recording, sessionTimeMs: 0, savedThroughMs: nil).pill, .recording)
        XCTAssertEqual(CaptureRecordingState(phase: .pausing, sessionTimeMs: 0, savedThroughMs: nil).pill, .paused)
        XCTAssertEqual(CaptureRecordingCopy.stoppedBanner, "Stopped · Not recording")
        XCTAssertFalse(CaptureRecordingCopy.stoppedBanner.contains("Saved"))
    }

    func testAStoppedEngineWithNothingInFlightAndNoSaveIsAFailedStop() {
        let stopped = CaptureRecordingState(phase: .stopped, sessionTimeMs: 4_000, savedThroughMs: 4_000)
        XCTAssertNil(stopped.stopFailure(isWorking: true, recorded: nil), "still saving: not yet a failure")
        XCTAssertEqual(stopped.stopFailure(isWorking: false, recorded: nil), .saveFailed, "however the engine got here")
        XCTAssertEqual(stopped.stopFailure(isWorking: false, recorded: .deleteFailed), .deleteFailed)
        XCTAssertEqual(stopped.stopFailure(isWorking: true, recorded: .deleteFailed), .deleteFailed,
                       "the failure stays on screen while its retry runs")
        for phase: CapturePhase in [.recording, .pausing, .paused, .stopping] {
            let state = CaptureRecordingState(phase: phase, sessionTimeMs: 4_000, savedThroughMs: 4_000)
            XCTAssertNil(state.stopFailure(isWorking: false, recorded: .saveFailed), "\(phase)")
        }
    }

    func testAFailedStopSaysWhatFailedAndWhatIsStillOnThisIPhone() {
        XCTAssertEqual(CaptureRecordingCopy.stopFailureTitle(.saveFailed), "JOVRA could not finish saving this recording")
        XCTAssertEqual(CaptureRecordingCopy.stopFailureMessage(.saveFailed, savedThroughMs: at4112),
                       "Video up to 41:12 is on this iPhone. JOVRA will look for it the next time it opens.")
        for nothing in [nil, 0] as [Int?] {
            XCTAssertEqual(CaptureRecordingCopy.stopFailureMessage(.saveFailed, savedThroughMs: nothing),
                           "Nothing from this recording was confirmed as saved on this iPhone.", "no time is invented")
        }
        XCTAssertEqual(CaptureRecordingCopy.stopFailureTitle(.deleteFailed), "This recording could not be deleted")
        XCTAssertEqual(CaptureRecordingCopy.stopFailureMessage(.deleteFailed, savedThroughMs: at4112),
                       "It is still on this iPhone. Try deleting it again.")
        XCTAssertEqual(CaptureRecordingCopy.stopFailureAnnouncement(.saveFailed), "Recording stopped. JOVRA could not finish saving it.")
        XCTAssertEqual(CaptureRecordingCopy.stopFailureAnnouncement(.deleteFailed),
                       "Recording stopped. It could not be deleted and is still on this iPhone.")
    }

    func testAnAutomaticStopIsExplainedOnlyFromStoredCaptureEvents() {
        func recording(_ events: [SessionCaptureEvent]?) -> SessionRecording {
            let part = SessionSegment(id: "first", index: 0, file: .init(path: "originals/first.mp4"),
                                      startMs: 0, durationMs: at4112, frameRate: .init(num: 60, den: 1),
                                      width: 1920, height: 1080, codec: .h264, hasAudio: false, finalized: true)
            return SessionRecording(mode: .simulatorFixture, durationMs: at4112, segments: [part], gaps: [],
                                    microphone: .notRequested, mediaAvailable: true, captureEvents: events)
        }
        XCTAssertNil(CaptureRecordingCopy.automaticStopReason(recording(nil)), "the player's own Stop needs no reason")
        XCTAssertNil(CaptureRecordingCopy.automaticStopReason(recording([.init(tMs: 10, kind: .courtModeOn)])))
        XCTAssertEqual(CaptureRecordingCopy.automaticStopReason(recording([.init(tMs: at4112, kind: .lowStorageStop)])),
                       "Storage full. Everything up to 41:12 is saved.")
        XCTAssertEqual(CaptureRecordingCopy.automaticStopReason(recording([.init(tMs: at4112, kind: .lowBatteryStop)])),
                       "Battery almost empty. Everything up to 41:12 is saved.")
    }

    func testAnInterruptedPauseIsNotThePlayersPause() {
        let state = CaptureRecordingState(phase: .paused, sessionTimeMs: at4112, savedThroughMs: at4112,
                                          interruption: CaptureInterruption(startMs: at4112, reason: .interruption))
        XCTAssertFalse(state.isPlayerPause, "the interruption sheet, not the Paused banner, explains this pause")
    }

    func testSaveStatusGapsAndTheInterruptionQuestionUseTheStoriesWords() {
        XCTAssertEqual(CaptureRecordingCopy.savedThrough(at4112), "Saved through 41:12")
        XCTAssertEqual(CaptureRecordingCopy.gap(SessionGap(startMs: at4112, endMs: at4131, reason: .interruption)),
                       "Gap 41:12–41:31 · interruption")
        XCTAssertEqual(CaptureRecordingCopy.gap(SessionGap(startMs: 7_000, endMs: 8_000, reason: .other)), "Gap 0:07–0:08 · not saved")
        XCTAssertEqual(CaptureRecordingCopy.gap(SessionGap(startMs: 7_000, endMs: 7_000, reason: .other)), "Stopped at 0:07 · not saved",
                       "a crash gap with no proven length is not drawn as an empty range")
        XCTAssertEqual(CaptureRecordingCopy.gap(SessionGap(startMs: 7_200, endMs: 7_900, reason: .other)), "Stopped at 0:07 · not saved",
                       "a gap shorter than the clock can show is not drawn as 0:07–0:07")
        let interruption = CaptureInterruption(startMs: at4112, reason: .interruption, segmentFinalized: true)
        let feedback = CaptureRecordingCopy.feedback(interruption, savedThroughMs: at4112, hasGaps: false)
        XCTAssertEqual(CaptureRecordingCopy.interruptionTitle(interruption), "Recording stopped at 41:12\u{00A0}— Resume?")
        XCTAssertEqual(feedback.message,
                       "Something else needed the camera, such as a call, Siri or an alarm. Everything up to 41:12 is saved.")
        XCTAssertEqual(feedback.confirmation, "Segment saved · Saved through 41:12")
        XCTAssertEqual(feedback.announcement,
                       "Recording interrupted. Everything up to 41:12 is saved.")
    }

    func testUnconfirmedInterruptionNeverReportsTheStopTimeAsSaved() {
        let empty = CaptureInterruption(startMs: 9000, reason: .cameraError)
        for saved in [nil, 0] as [Int?] {
            let feedback = CaptureRecordingCopy.feedback(empty, savedThroughMs: saved, hasGaps: true)
            XCTAssertTrue(feedback.message.hasPrefix("The camera stopped working."))
            XCTAssertFalse(feedback.message.contains("0:09"))
            XCTAssertTrue(feedback.message.contains("Nothing from this recording was confirmed"))
            XCTAssertEqual(feedback.message, feedback.announcement)
            XCTAssertNil(feedback.confirmation)
        }
        for saved in [4000, 9000] {
            let partial = CaptureRecordingCopy.feedback(empty, savedThroughMs: saved, hasGaps: false)
            XCTAssertTrue(partial.message.contains(saved == 4000 ? "0:04" : "0:09"))
            XCTAssertEqual(partial.message, partial.announcement)
            XCTAssertNil(partial.confirmation)
        }
        let good = CaptureInterruption(startMs: 9000, reason: .cameraError, segmentFinalized: true)
        let gapped = CaptureRecordingCopy.feedback(good, savedThroughMs: 9000, hasGaps: true)
        XCTAssertEqual(gapped.confirmation, "Segment saved · Saved through 0:09")
        XCTAssertEqual(gapped.message, "The camera stopped working. The last confirmed video ends at 0:09.")
        XCTAssertEqual(gapped.message, gapped.announcement)
        XCTAssertFalse(gapped.message.contains("Everything"))
        XCTAssertFalse(gapped.announcement.contains("Everything"))
    }

    func testEveryGapReasonHasItsOwnWords() {
        let words = SessionGapReason.allCases.map(CaptureRecordingCopy.reason)
        XCTAssertEqual(Set(words).count, SessionGapReason.allCases.count)
        XCTAssertFalse(words.contains(where: \.isEmpty))
    }

    func testARecoveryReportNamesSegmentsAsThePlayerSeesThem() {
        XCTAssertEqual(CaptureRecordingCopy.segmentName("originals/segment-0.mp4"), "Part 1")
        XCTAssertEqual(CaptureRecordingCopy.segmentName("originals/segment-11.mp4"), "Part 12")
        XCTAssertEqual(CaptureRecordingCopy.segmentName("originals/clip.mp4"), "clip.mp4")
    }

    func testTheRoutePhaseFollowsTheEngineAndOnlyAnAcknowledgedSaveIsSaved() {
        XCTAssertEqual(CaptureRoutePhase(enginePhase: nil, isSaved: false), .framing)
        XCTAssertEqual(CaptureRoutePhase(enginePhase: .ready, isSaved: false), .framing)
        for phase: CapturePhase in [.recording, .pausing, .paused, .stopping] {
            XCTAssertEqual(CaptureRoutePhase(enginePhase: phase, isSaved: false), .recording, "\(phase)")
        }
        XCTAssertEqual(CaptureRoutePhase(enginePhase: .stopped, isSaved: false), .recording,
                       "a stop whose save failed stays where the failure is shown")
        XCTAssertEqual(CaptureRoutePhase(enginePhase: .stopped, isSaved: true), .saved)
    }

    func testWithoutASetupTheRouteOpensWithAValidSinglesDraft() {
        let draft = CaptureSetupChoices.defaultSinglesDraft
        XCTAssertTrue(draft.isValid)
        XCTAssertEqual(draft.title, "Singles match")
        XCTAssertEqual(draft.seed.players.map(\.displayName), ["Player A", "Player B"])
        XCTAssertEqual(draft.seed.format.setsToWin, .value2)
    }

    @MainActor
    func testAnnouncementsWaitForCurrentSpeech() {
        let announcement = PoliteAnnouncer.announcement("Segment saved · Saved through 0:04")
        XCTAssertEqual(String(announcement.characters), "Segment saved · Saved through 0:04")
        XCTAssertEqual(announcement.accessibilitySpeechAnnouncementPriority, .low)
    }
}

final class CaptureKeepAwakeTests: XCTestCase {
    @MainActor
    func testTheScreenStaysAwakeOnlyWhileRecording() {
        var applied: [Bool] = []
        let keepAwake = CaptureKeepAwake { applied.append($0) }
        keepAwake.update(for: .ready)
        keepAwake.update(for: .recording)
        keepAwake.update(for: .recording)
        keepAwake.update(for: .pausing)
        keepAwake.update(for: .paused)
        keepAwake.update(for: .recording)
        keepAwake.release()
        keepAwake.update(for: .stopped)
        XCTAssertEqual(applied, [true, false, true, false])
        XCTAssertFalse(keepAwake.isHoldingScreenAwake)
    }
}
