// GSEC (L2c): round video recorder — state machine (press and hold → record ≤ 60 s → encode → preview → send).
// The camera is abstracted so the flow is tested on macOS and shown in the simulator gallery with a placeholder.
import Foundation
import SwiftUI

/// What the recorder needs from a camera. `GsecFrontCamera` (iOS) implements it with AVCaptureSession.
@MainActor
public protocol GsecRoundVideoCamera: AnyObject {
    /// Starts the capture session (asks for camera + microphone permission). Throws when not available.
    func start() async throws
    func stop()
    /// Starts recording a movie; `completion` is called once, on the main actor, when the recording ends —
    /// after `stopRecording()` or automatically at `maxDuration`.
    func startRecording(to url: URL, maxDuration: TimeInterval, completion: @escaping @MainActor (Result<URL, Error>) -> Void)
    func stopRecording()
    /// Live preview (mirrored front camera).
    var previewView: AnyView { get }
}

public enum GsecRoundVideoRecorderError: Error, Equatable {
    case cameraUnavailable
    case permissionDenied
    case recordingFailed
}

@MainActor
public final class GsecRoundVideoRecorderModel: ObservableObject {
    public enum Phase: Equatable {
        case starting
        case ready
        /// No camera (simulator / denied): the UI shows a placeholder instead of the preview.
        case unavailable(GsecRoundVideoRecorderError)
        case recording(startedAt: Date)
        case processing
        case preview(GsecRoundVideoFile)
        case failed
    }

    @Published public private(set) var phase: Phase
    /// 0…1 of `maxDuration` while recording.
    @Published public private(set) var progress: Double = 0
    @Published public private(set) var elapsed: TimeInterval = 0

    public let camera: GsecRoundVideoCamera?
    public let maxDuration: TimeInterval
    private let workDirectory: URL
    private let encode: (URL, URL) async throws -> GsecRoundVideoFile
    private var timer: Timer?
    private var recordingURL: URL?

    public init(camera: GsecRoundVideoCamera?,
                maxDuration: TimeInterval = GsecRoundVideo.maxDuration,
                workDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("gsec-round-video", isDirectory: true),
                phase: Phase? = nil,
                encode: ((URL, URL) async throws -> GsecRoundVideoFile)? = nil) {
        self.camera = camera
        self.maxDuration = maxDuration
        self.workDirectory = workDirectory
        self.phase = phase ?? (camera == nil ? .unavailable(.cameraUnavailable) : .starting)
        self.encode = encode ?? { input, directory in
            try await GsecRoundVideoEncoder.encode(input: input, outputDirectory: directory, mirrored: false)
        }
    }

    public var isRecording: Bool {
        if case .recording = phase { return true }
        return false
    }

    public func start() async {
        guard let camera, phase == .starting || phase == .failed else { return }
        do {
            try await camera.start()
            phase = .ready
        } catch let error as GsecRoundVideoRecorderError {
            phase = .unavailable(error)
        } catch {
            phase = .unavailable(.cameraUnavailable)
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        camera?.stop()
    }

    // MARK: Press and hold

    public func pressBegan() {
        guard let camera, phase == .ready else { return }
        try? FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        let url = workDirectory.appendingPathComponent("capture-\(UUID().uuidString).mov")
        recordingURL = url
        let startedAt = Date()
        phase = .recording(startedAt: startedAt)
        progress = 0
        elapsed = 0
        camera.startRecording(to: url, maxDuration: maxDuration) { [weak self] result in
            self?.recordingFinished(result)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(startedAt: startedAt) }
        }
    }

    public func pressEnded() {
        guard isRecording else { return }
        camera?.stopRecording()
    }

    func tick(startedAt: Date, now: Date = Date()) {
        elapsed = min(now.timeIntervalSince(startedAt), maxDuration)
        progress = elapsed / maxDuration
    }

    func recordingFinished(_ result: Result<URL, Error>) {
        timer?.invalidate()
        timer = nil
        switch result {
        case .success(let url):
            phase = .processing
            Task { await process(url) }
        case .failure:
            if let recordingURL { try? FileManager.default.removeItem(at: recordingURL) }
            phase = .ready // e.g. too short / interrupted: just allow another try
        }
    }

    func process(_ url: URL) async {
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try await encode(url, workDirectory)
            phase = .preview(file)
        } catch GsecRoundVideoEncoderError.tooShort {
            phase = .ready
        } catch {
            phase = .failed
        }
    }

    // MARK: Preview

    public func retake() {
        if case .preview(let file) = phase { discard(file) }
        progress = 0
        elapsed = 0
        phase = camera == nil ? .unavailable(.cameraUnavailable) : .ready
    }

    /// Returns the file to send and leaves the preview (the caller deletes the file after the upload).
    public func takeFileForSending() -> GsecRoundVideoFile? {
        guard case .preview(let file) = phase else { return nil }
        stop()
        return file
    }

    public func cancel() {
        if case .preview(let file) = phase { discard(file) }
        stop()
    }

    private func discard(_ file: GsecRoundVideoFile) {
        try? FileManager.default.removeItem(at: file.url)
        try? FileManager.default.removeItem(at: file.thumbnailURL)
    }
}
