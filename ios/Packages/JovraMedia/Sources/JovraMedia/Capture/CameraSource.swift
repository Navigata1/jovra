@preconcurrency import AVFoundation
import Foundation
import JovraCore

public enum CaptureSourceFailure: Error, Equatable, Sendable { case interrupted, mediaServicesReset }

/// Maps capture-clock presentation times onto a single recording segment.
struct CameraSampleTimeline {
    let recordingBoundary: CMTime
    let segmentStart: CMTime
    private let startup: CMTime
    private let frameDuration: CMTime
    private var firstVideo: CMTime?

    init(recordingBoundary: CMTime, segmentStart: CMTime, startup: CMTime = .zero,
         frameDuration: CMTime = CMTime(value: 1, timescale: 60)) {
        self.startup = startup
        self.frameDuration = frameDuration
        self.recordingBoundary = recordingBoundary
        self.segmentStart = segmentStart
    }

    mutating func offset(for timestamp: CMTime, mediaType: AVMediaType) -> CMTime? {
        // Delivery can lag capture. A frame from the preview must never define
        // recording zero, even if its delegate callback arrives after Record.
        guard timestamp.isNumeric, CMTimeCompare(timestamp, recordingBoundary) >= 0 else { return nil }
        if firstVideo == nil, mediaType == .video { firstVideo = timestamp }
        guard let firstVideo, CMTimeCompare(timestamp, firstVideo) >= 0 else { return nil }
        // The next exposure is about one frame away, plus setup and normal frame jitter, so a wait
        // under two frames missed no picture and is not a gap. A longer wait has no picture,
        // so keep the entire wait on the session clock.
        let elapsed = CMTimeAdd(startup, CMTimeSubtract(firstVideo, recordingBoundary))
        let allowance = CMTimeMultiply(frameDuration, multiplier: 2)
        let start = elapsed < allowance ? segmentStart : CMTimeAdd(segmentStart, elapsed)
        return CMTimeSubtract(start, firstVideo)
    }
}

/// Device adapter for the same sample-buffer writer as the fixture camera. Lens/locks and real-time
/// endurance remain UNVERIFIED until the physical-device gate; compilation alone is not capture evidence.
public final class CameraSource: NSObject, CaptureSource, AVCaptureVideoDataOutputSampleBufferDelegate,
    AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    public let mode = SessionRecordingMode.camera
    public let label = "Camera"
    private let control = DispatchQueue(label: "com.islanddevcrew.jovra.camera.control")
    private let samples = DispatchQueue(label: "com.islanddevcrew.jovra.camera.samples")
    private let lock = NSLock()
    private var session = AVCaptureSession()
    private var cameraDevice: AVCaptureDevice?
    private var onSample: (@Sendable (CaptureSample) throws -> Void)?
    private var onFailure: (@Sendable (any Error) -> Void)?
    private var timeline: CameraSampleTimeline?
    private var lastPreset: CapturePreset?
    private var lastMicrophone = SessionRecordingMicrophone.notRequested
    private var resetRequired = false
    private var observation = UUID()
    private var observers: [NSObjectProtocol] = []

    // SwiftUI must never wait for startRunning on the camera queue, even during cold setup.
    private var configuredPreview: AVCaptureSession
    public override init() { configuredPreview = session; super.init() }
    public var previewSession: AVCaptureSession { lock.withLock { configuredPreview } }
    deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }
    public func prepare(preset: CapturePreset, microphone: SessionRecordingMicrophone) async throws -> CaptureSourceFormat {
        try control.sync {
            let format = try configure(preset: preset, microphone: microphone)
            session.startRunning() // Framing preview uses automatic focus/exposure until record start.
            lock.withLock { configuredPreview = session }
            return format
        }
    }
    private func configure(preset: CapturePreset, microphone: SessionRecordingMicrophone) throws -> CaptureSourceFormat {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { throw CaptureError.sourceFailed("Camera permission is required") }
        guard !session.isRunning else { throw CaptureError.invalidState }
        session = AVCaptureSession()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        #if os(iOS)
        let type: AVCaptureDevice.DeviceType = preset.useUltraWide ? .builtInUltraWideCamera : .builtInWideAngleCamera
        let selected = AVCaptureDevice.default(type, for: .video, position: .back)
        #else
        let selected = AVCaptureDevice.default(for: .video)
        #endif
        guard let camera = selected else { throw CaptureError.noVideo }
        let fps = Double(preset.frameRate.num) / Double(preset.frameRate.den)
        guard let format = camera.formats.first(where: {
            let size = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            return size.width == preset.width && size.height == preset.height && $0.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= fps && fps <= $0.maxFrameRate }
        }) else { throw CaptureError.unsupportedPreset }
        let input = try AVCaptureDeviceInput(device: camera)
        guard session.canAddInput(input) else { throw CaptureError.unsupportedPreset }; session.addInput(input)
        let video = AVCaptureVideoDataOutput()
        video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        video.alwaysDiscardsLateVideoFrames = false
        video.setSampleBufferDelegate(self, queue: samples)
        guard session.canAddOutput(video) else { throw CaptureError.unsupportedPreset }; session.addOutput(video)
        if let connection = video.connection(with: .video) {
            #if os(iOS)
            if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
            #endif
            if connection.isVideoRotationAngleSupported(0) { connection.videoRotationAngle = 0 }
        }
        var audioPresent = false
        if microphone == .granted, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let microphoneDevice = AVCaptureDevice.default(for: .audio), let audioInput = try? AVCaptureDeviceInput(device: microphoneDevice),
           session.canAddInput(audioInput) {
            session.addInput(audioInput)
            let audio = AVCaptureAudioDataOutput(); audio.setSampleBufferDelegate(self, queue: samples)
            if session.canAddOutput(audio) { session.addOutput(audio); audioPresent = true }
        }
        // Adding an input can negotiate the session's default cadence. Pin the selected
        // device format only after all inputs and outputs have joined the session.
        try camera.lockForConfiguration()
        defer { camera.unlockForConfiguration() }
        camera.activeFormat = format
        let interval = CMTime(value: Int64(preset.frameRate.den), timescale: Int32(preset.frameRate.num))
        camera.activeVideoMinFrameDuration = interval; camera.activeVideoMaxFrameDuration = interval
        if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
        if camera.isExposureModeSupported(.continuousAutoExposure) { camera.exposureMode = .continuousAutoExposure }
        if camera.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { camera.whiteBalanceMode = .continuousAutoWhiteBalance }
        cameraDevice = camera
        lastPreset = preset; lastMicrophone = microphone; resetRequired = false
        _ = replaceObservation()
        return CaptureSourceFormat(width: preset.width, height: preset.height, frameRate: preset.frameRate, hasAudio: audioPresent)
    }
    public func start(at sessionTime: CMTime, onSample: @escaping @Sendable (CaptureSample) throws -> Void,
                      onFailure: @escaping @Sendable (any Error) -> Void) async throws {
        try await start(at: sessionTime, setupDelay: .zero, onSample: onSample, onFailure: onFailure)
    }
    public func start(at sessionTime: CMTime, setupDelay: CMTime,
                      onSample: @escaping @Sendable (CaptureSample) throws -> Void,
                      onFailure: @escaping @Sendable (any Error) -> Void) async throws {
        let requested = CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), setupDelay)
        try control.sync {
            if resetRequired, let preset = lastPreset { _ = try configure(preset: preset, microphone: lastMicrophone) }
            if let camera = cameraDevice {
                try camera.lockForConfiguration()
                if camera.isFocusModeSupported(.locked) { camera.focusMode = .locked }
                if camera.isExposureModeSupported(.locked) { camera.exposureMode = .locked }
                if camera.isWhiteBalanceModeSupported(.locked) { camera.whiteBalanceMode = .locked }
                camera.unlockForConfiguration()
            }
            try beginDelivery(at: sessionTime, requested: requested, onSample: onSample, onFailure: onFailure) {
                session.startRunning()
                guard session.isRunning, let clock = session.synchronizationClock else { return nil }
                lock.withLock { configuredPreview = session }
                return CMClockGetTime(clock)
            }
        }
    }

    /// Register interruption delivery while samples are still gated. A system
    /// notification may arrive synchronously as startRunning brings the camera up.
    @discardableResult
    func beginDelivery(at sessionTime: CMTime, requested: CMTime? = nil, onSample: @escaping @Sendable (CaptureSample) throws -> Void,
                       onFailure: @escaping @Sendable (any Error) -> Void, startSession: () -> CMTime?) throws -> UUID {
        let generation = replaceObservation()
        lock.withLock {
            self.onSample = nil
            timeline = nil
            self.onFailure = onFailure
        }
        guard let boundary = startSession(), boundary.isNumeric else {
            lock.withLock { self.onFailure = nil }
            throw CaptureError.sourceFailed("Camera synchronization time unavailable")
        }
        // On Resume, startRunning itself may block. Measure that wait on the host clock,
        // but continue to reject any queued sample predating the camera's ready boundary.
        let startup = requested.map { CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), $0) } ?? .zero
        let rate = lastPreset?.frameRate ?? RecordedFrameRate(num: 60, den: 1)
        lock.withLock {
            timeline = CameraSampleTimeline(recordingBoundary: boundary, segmentStart: sessionTime, startup: startup,
                                            frameDuration: CMTime(value: Int64(rate.den), timescale: Int32(rate.num)))
            self.onSample = onSample
        }
        return generation
    }

    // Called on the control queue for preview setup and every recording attempt,
    // including a Resume that keeps the same AVCaptureSession.
    @discardableResult
    func replaceObservation() -> UUID {
        let generation = UUID()
        lock.withLock { observation = generation }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        observers.append(NotificationCenter.default.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in
            self?.reportFailure(CaptureSourceFailure.interrupted, from: generation)
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] notification in
            guard let self else { return }
            let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError
            #if os(iOS)
            if error?.code == .mediaServicesWereReset {
                self.control.async {
                    if self.lock.withLock({ self.observation == generation }) { self.resetRequired = true }
                }
                self.reportFailure(CaptureSourceFailure.mediaServicesReset, from: generation)
                return
            }
            #endif
            self.reportFailure(error ?? CaptureError.sourceFailed("Camera runtime failure"), from: generation)
        })
        return generation
    }
    func reportFailure(_ error: any Error, from generation: UUID? = nil) {
        // removeObserver cannot recall a notification already in flight.
        let handler = lock.withLock { generation == nil || generation == observation ? onFailure : nil }
        handler?(error)
    }

    public func stop() async {
        control.sync { session.stopRunning() }
        lock.withLock { onSample = nil; onFailure = nil }
    }
    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let mediaType: AVMediaType = output is AVCaptureVideoDataOutput ? .video : .audio
        let mapping = lock.withLock { () -> (CMTime, @Sendable (CaptureSample) throws -> Void, @Sendable (any Error) -> Void)? in
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            guard let onSample, let onFailure, let offset = timeline?.offset(for: timestamp, mediaType: mediaType) else { return nil }
            return (offset, onSample, onFailure)
        }
        guard let (offset, handler, failure) = mapping else { return }
        do {
            let retimed = try retimeCaptureSample(sampleBuffer, offset: offset)
            guard CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(retimed), .zero) >= 0 else { return }
            try handler(CaptureSample(buffer: retimed, mediaType: mediaType))
        } catch { failure(error) }
    }
}
