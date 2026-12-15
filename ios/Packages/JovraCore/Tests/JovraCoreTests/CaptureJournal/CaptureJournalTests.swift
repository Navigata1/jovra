import Foundation
import Testing
@testable import JovraCore

@Test func durableJournalReopensWithOnlyConfirmedMediaAndSegmentIntent() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("capture-journal.json")
    let journal = try CaptureJournal(url: url, sessionID: "capture-test", mode: .simulatorFixture, microphone: .denied)
    let segment = SessionSegment(id: "segment-0", index: 0, file: RecordFileReference(path: "originals/segment-0.mp4"), startMs: 0, durationMs: 0, frameRate: RecordedFrameRate(num: 30, den: 1), width: 1280, height: 720, codec: .h264, hasAudio: false, finalized: false)
    try journal.beginSegment(segment)
    let intended = try CaptureJournal.open(url: url).snapshot()
    #expect(intended.segments.count == 1)
    #expect(intended.lastConfirmedMediaTime == nil)
    try journal.confirmDurableMedia(segmentID: segment.id, segmentDurationMs: 2000, sessionTime: MediaTime(value: 2, timescale: 1), bytes: 4096)
    let confirmed = try CaptureJournal.open(url: url).snapshot()
    #expect(confirmed.lastConfirmedMediaTime == (try MediaTime(value: 2, timescale: 1)))
    #expect(confirmed.segments[0].file.bytes == 4096)
    #expect(confirmed.segments[0].finalized == false)
    try journal.finalizeSegment(id: segment.id)
    try journal.appendGap(SessionGap(startMs: 2000, endMs: 5000, reason: .userPaused))
    try journal.finish()
    let saved = try CaptureJournal.open(url: url).snapshot()
    #expect(saved.recording.segments[0].finalized)
    #expect(saved.recording.gaps == [SessionGap(startMs: 2000, endMs: 5000, reason: .userPaused)])
    #expect(saved.recording.microphone == .denied)
    #expect(saved.recording.mediaAvailable)
}

private final class JournalWriteFault: @unchecked Sendable {
    private let lock = NSLock()
    private var fail = false
    func enable() { lock.withLock { fail = true } }
    func check() throws { if lock.withLock({ fail }) { throw CocoaError(.fileWriteOutOfSpace) } }
}
@Test func failedJournalReplacementPreservesPreviouslyDurableSnapshot() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("capture-journal.json")
    let fault = JournalWriteFault()
    let journal = try CaptureJournal(url: url, sessionID: "capture-test", mode: .camera, microphone: .notRequested, beforeReplace: { try fault.check() })
    fault.enable()
    #expect(throws: (any Error).self) { try journal.appendGap(SessionGap(startMs: 0, endMs: 1000, reason: .interruption)) }
    #expect(journal.snapshot().gaps.isEmpty)
    #expect(try CaptureJournal.open(url: url).snapshot().gaps.isEmpty)
    #expect(throws: CaptureJournalError.alreadyExists) { try CaptureJournal(url: url, sessionID: "other", mode: .camera, microphone: .granted) }
}

@Test func journalRefusesOverlappingSegmentsAndUnrelatedSavedThroughTime() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let journal = try CaptureJournal(url: folder.appendingPathComponent("journal.json"), sessionID: "guard-test", mode: .camera, microphone: .denied)
    let first = SessionSegment(id: "first", index: 0, file: RecordFileReference(path: "originals/first.mp4"), startMs: 0, durationMs: 0, frameRate: RecordedFrameRate(num: 30, den: 1), width: 1280, height: 720, codec: .h264, hasAudio: false, finalized: false)
    try journal.beginSegment(first)
    let prior = journal.snapshot()
    #expect(throws: CaptureJournalError.regressingCheckpoint) {
        try journal.confirmDurableMedia(segmentID: "first", segmentDurationMs: 2000, sessionTime: MediaTime(value: 10, timescale: 1), bytes: 4096)
    }
    #expect(journal.snapshot() == prior)
    try journal.confirmDurableMedia(segmentID: "first", segmentDurationMs: 2000, sessionTime: MediaTime(value: 20005, timescale: 10000), bytes: 4096)
    try journal.finalizeSegment(id: "first")
    var overlap = first; overlap.id = "second"; overlap.index = 1; overlap.startMs = 1000; overlap.file.path = "originals/second.mp4"
    #expect(throws: CaptureJournalError.invalidSegment) { try journal.beginSegment(overlap) }
    #expect(journal.snapshot().segments.count == 1)
}

@Test func aFailedResumeNeverCommitsAnInterruptionGapOnItsOwn() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("journal.json")
    let journal = try CaptureJournal(url: url, sessionID: "resume", mode: .camera, microphone: .denied)
    let first = SessionSegment(id: "first", index: 0, file: RecordFileReference(path: "originals/first.mp4"),
                               startMs: 0, durationMs: 0, frameRate: .init(num: 60, den: 1),
                               width: 1920, height: 1080, codec: .h264, hasAudio: false, finalized: false)
    try journal.beginSegment(first)
    try journal.confirmDurableMedia(segmentID: first.id, segmentDurationMs: 5267,
                                    sessionTime: MediaTime(value: 3160, timescale: 600), bytes: 1000)
    var next = first
    next.id = "second"; next.index = 1; next.file.path = "originals/second.mp4"; next.startMs = 6000
    let gap = SessionGap(startMs: 5267, endMs: 6000, reason: .interruption)
    let before = journal.snapshot()
    for _ in 0..<2 {
        #expect(throws: CaptureJournalError.invalidSegment) { try journal.beginSegment(next, after: gap) }
    }
    #expect(try CaptureJournal.open(url: url).snapshot() == before)
    try journal.finalizeSegment(id: first.id)
    try journal.beginSegment(next, after: gap)
    let saved = try CaptureJournal.open(url: url).snapshot()
    #expect(saved.gaps == [gap])
    #expect(saved.segments.map(\.id) == ["first", "second"])
    #expect(saved.revision == before.revision + 2)
    try journal.finalizeSegment(id: next.id)
    try journal.appendGap(.init(startMs: 6000, endMs: 7000, reason: .interruption))
    var third = next
    third.id = "third"; third.index = 2; third.file.path = "originals/third.mp4"; third.startMs = 9000
    let prior = journal.snapshot()
    #expect(throws: CaptureJournalError.invalidGap) {
        try journal.beginSegment(third, after: .init(startMs: 6500, endMs: 9000, reason: .interruption))
    }
    #expect(try CaptureJournal.open(url: url).snapshot() == prior)

}

@Test func latePictureAndGapReplaceTheEmptyIntentAtomically() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("journal.json")
    let fault = JournalWriteFault()
    let journal = try CaptureJournal(url: url, sessionID: "late", mode: .camera, microphone: .denied,
                                     beforeReplace: { try fault.check() })
    let intent = SessionSegment(id: "first", index: 0, file: RecordFileReference(path: "originals/first.mp4"),
                                startMs: 0, durationMs: 0, frameRate: .init(num: 60, den: 1),
                                width: 1920, height: 1080, codec: .h264, hasAudio: false, finalized: false)
    try journal.beginSegment(intent)
    let original = journal.snapshot()
    fault.enable()
    #expect(throws: CocoaError.self) { try journal.resolveEmptySegment(intent, firstPictureMs: 9000) }
    #expect(journal.snapshot() == original)
    let reopened = try CaptureJournal.open(url: url)
    #expect(reopened.snapshot() == original)
    try reopened.resolveEmptySegment(intent, firstPictureMs: 9000)
    let updated = try CaptureJournal.open(url: url).snapshot()
    #expect(updated.gaps == [.init(startMs: 0, endMs: 9000, reason: .other)])
    #expect(updated.segments.first?.startMs == 9000)
    #expect(throws: CaptureJournalError.invalidSegment) { try reopened.resolveEmptySegment(intent, firstPictureMs: nil) }
    try reopened.confirmDurableMedia(segmentID: intent.id, segmentDurationMs: 1000,
                                     sessionTime: MediaTime(value: 10, timescale: 1), bytes: 1000)
    let confirmed = try #require(reopened.snapshot().segments.first)
    #expect(throws: CaptureJournalError.invalidSegment) { try reopened.resolveEmptySegment(confirmed, firstPictureMs: nil) }
    #expect(try CaptureJournal.open(url: url).snapshot().segments == [confirmed])
}
