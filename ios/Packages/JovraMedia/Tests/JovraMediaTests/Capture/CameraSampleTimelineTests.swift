import AVFoundation
import Testing
@testable import JovraMedia

@Test func previewSamplesCannotEstablishTheRecordingEpoch() throws {
    // A delayed preview frame arrives after Record. The following real frame
    // would be held nine seconds away if this preview frame established zero.
    let boundary = CMTime(value: 600, timescale: 60)
    let first = CMTime(value: 601, timescale: 60)
    let next = CMTime(value: 602, timescale: 60)
    var timeline = CameraSampleTimeline(recordingBoundary: boundary, segmentStart: .zero)

    #expect(timeline.offset(for: CMTime(value: 60, timescale: 60), mediaType: .video) == nil)
    #expect(timeline.offset(for: boundary, mediaType: .audio) == nil)
    let startOffsetValue = timeline.offset(for: first, mediaType: .video)
    let startOffset = try #require(startOffsetValue)
    #expect(CMTimeAdd(first, startOffset) == .zero)
    let nextOffsetValue = timeline.offset(for: next, mediaType: .video)
    let nextOffset = try #require(nextOffsetValue)
    #expect(CMTimeAdd(next, nextOffset) == CMTime(value: 1, timescale: 60))
}

@Test func resumedVideoAndAudioStayInsideTheNewSegment() throws {
    let boundary = CMTime(value: 1500, timescale: 60)
    let start = CMTime(value: 240, timescale: 60)
    var timeline = CameraSampleTimeline(recordingBoundary: boundary, segmentStart: start)
    #expect(timeline.offset(for: .invalid, mediaType: .video) == nil)
    let offsetValue = timeline.offset(for: boundary, mediaType: .video)
    let offset = try #require(offsetValue)
    #expect(CMTimeAdd(boundary, offset) == start)
    let earlier = CMTime(value: 1499, timescale: 60)
    #expect(timeline.offset(for: earlier, mediaType: .audio) == nil)
    let later = CMTime(value: 1501, timescale: 60)
    #expect(timeline.offset(for: later, mediaType: .audio) == offset)
}

@Test func interruptionDuringCameraStartupReachesTheRecording() async throws {
    let source = CameraSource()
    try await confirmation(expectedCount: 1) { observed in
        _ = try source.beginDelivery(at: .zero, onSample: { _ in Issue.record("Unexpected sample") }, onFailure: { error in
            #expect(error as? CaptureSourceFailure == .interrupted)
            observed()
        }) {
            source.reportFailure(CaptureSourceFailure.interrupted)
            return .zero
        }
    }
}

@Test func failedCameraStartupReleasesTheFailureHandler() async {
    let source = CameraSource()
    await confirmation(expectedCount: 0) { unexpected in
        #expect(throws: CaptureError.self) {
            try source.beginDelivery(at: .zero, onSample: { _ in }, onFailure: { _ in unexpected() }) { nil }
        }
        source.reportFailure(CaptureSourceFailure.interrupted)
    }
}

@Test(arguments: [0, 20])
func delayedFirstPicturePreservesPostBoundaryElapsedTime(start: Int) throws {
    let boundary = CMTime(value: 600, timescale: 60)
    let first = CMTime(value: 1140, timescale: 60)
    let second = CMTime(value: 1141, timescale: 60)
    let segment = CMTime(value: Int64(start), timescale: 1)
    var timeline = CameraSampleTimeline(recordingBoundary: boundary, segmentStart: segment)
    #expect(timeline.offset(for: .zero, mediaType: .video) == nil)
    #expect(timeline.offset(for: boundary, mediaType: .audio) == nil)
    let mapped = timeline.offset(for: first, mediaType: .video)
    let offset = try #require(mapped)
    #expect(CMTimeAdd(first, offset) == CMTime(value: Int64(start + 9), timescale: 1))
    #expect(timeline.offset(for: second, mediaType: .video) == offset)
    #expect(timeline.offset(for: second, mediaType: .audio) == offset)
}

@Test func cameraStartupBeforeItsClockIsReadyAlsoCountsAsMissingTime() throws {
    let boundary = CMTime(value: 10, timescale: 1)
    var timeline = CameraSampleTimeline(recordingBoundary: boundary, segmentStart: CMTime(value: 20, timescale: 1),
                                        startup: CMTime(value: 8, timescale: 1))
    let first = CMTime(value: 11, timescale: 1)
    let mapped = timeline.offset(for: first, mediaType: .video)
    let offset = try #require(mapped)
    #expect(CMTimeAdd(first, offset) == CMTime(value: 29, timescale: 1))
}

// Measured on a phone at 60 fps: intervals reach 18.3 ms and setup adds a little more, so an unbroken
// recording's first picture can land 17 ms after Record. No picture is missing from it.
@Test(arguments: [(60, 17), (60, 33), (30, 34), (30, 66)])
func waitingForTheNextExposureIsNotMissingTime(rate: Int32, waitMs: Int64) throws {
    #expect(try firstPicture(after: waitMs, setupMs: 0, rate: rate) == CMTime(value: 20, timescale: 1))
}

@Test(arguments: [(60, 34), (30, 67)])
func aWaitOfTwoFramesOrMoreStaysOnTheSessionClock(rate: Int32, waitMs: Int64) throws {
    #expect(try firstPicture(after: waitMs, setupMs: 0, rate: rate) == CMTime(value: 20_000 + waitMs, timescale: 1000))
}

@Test func combinedSetupAndExposureDelayUsesOneAllowance() throws {
    #expect(try firstPicture(after: 12, setupMs: 12, rate: 60) == CMTime(value: 20, timescale: 1))
    #expect(try firstPicture(after: 20, setupMs: 20, rate: 60) == CMTime(value: 20_040, timescale: 1000))
}

/// Session time of the first picture in a segment that starts at 20 s.
private func firstPicture(after waitMs: Int64, setupMs: Int64, rate: Int32) throws -> CMTime {
    let boundary = CMTime(value: 10, timescale: 1)
    let first = CMTimeAdd(boundary, CMTime(value: waitMs, timescale: 1000))
    var timeline = CameraSampleTimeline(recordingBoundary: boundary, segmentStart: CMTime(value: 20, timescale: 1),
                                        startup: CMTime(value: setupMs, timescale: 1000),
                                        frameDuration: CMTime(value: 1, timescale: rate))
    let mapped = timeline.offset(for: first, mediaType: .video)
    return CMTimeAdd(first, try #require(mapped))
}

@Test func notificationsFromReplacedSessionsCannotInterruptTheCurrentSession() async throws {
    let source = CameraSource()
    let obsolete = source.replaceObservation()
    try await confirmation(expectedCount: 1) { observed in
        let current = try source.beginDelivery(at: .zero, onSample: { _ in Issue.record("Unexpected sample") }, onFailure: { error in
            #expect(error as? CaptureSourceFailure == .interrupted)
            observed()
        }) { .zero }
        source.reportFailure(CaptureSourceFailure.mediaServicesReset, from: obsolete)
        source.reportFailure(CaptureSourceFailure.interrupted, from: current)
    }
}

@Test func aResumeOnTheSameCameraDiscardsEarlierNotifications() async throws {
    let source = CameraSource()
    let session = source.previewSession
    let old = try source.beginDelivery(at: .zero, onSample: { _ in }, onFailure: { _ in }) { .zero }
    await source.stop()
    try await confirmation(expectedCount: 1) { observed in
        try source.beginDelivery(at: .zero, onSample: { _ in }, onFailure: { error in
            #expect(error as? CaptureSourceFailure == .interrupted)
            observed()
        }) { .zero }
        source.reportFailure(CaptureSourceFailure.mediaServicesReset, from: old)
        NotificationCenter.default.post(name: AVCaptureSession.wasInterruptedNotification, object: session)
    }
}
