import Foundation
import NovaCore
import NovaDomain

#if canImport(Speech) && os(iOS)
import Speech
import AVFoundation

/// On-device wake-word listener built on Apple's Speech framework. It keeps the
/// microphone open (preferring the glasses' HFP route) and runs continuous,
/// on-device recognition, emitting a detection each time the wake word is heard.
///
/// Apple limits a single recognition task's duration, so the task is transparently
/// restarted on completion/error to stay always-on. Recognition is forced
/// on-device (`requiresOnDeviceRecognition`) for privacy and to avoid cloud limits.
public final class SpeechWakeWordDetector: WakeWordListening, @unchecked Sendable {
    public let detections: AsyncStream<Void>
    private let detectionsCont: AsyncStream<Void>.Continuation

    private let recognizer: SFSpeechRecognizer?
    private let detector: WakeWordDetector
    private let engine = AVAudioEngine()
    // Speech callbacks are serialized onto MainActor; the tap only appends to its own request.

    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var running = false
    private var generation: UInt = 0
    private var tapInstalled = false

    public init(wakeWord: String = "Nova", locale: Locale = Locale(identifier: "en-US")) {
        self.recognizer = SFSpeechRecognizer(locale: locale)
        // Vision phrases are irrelevant here; we only need wake-word presence.
        self.detector = WakeWordDetector(wakeWord: wakeWord, visionPhrases: [])
        var cont: AsyncStream<Void>.Continuation!
        self.detections = AsyncStream(bufferingPolicy: .bufferingNewest(1)) { cont = $0 }
        self.detectionsCont = cont
    }

    @MainActor public func start() async throws {
        try Task.checkCancellation()
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw NovaError.audioSession("Speech recognizer unavailable")
        }
        try await ensureAuthorized()
        try configureSession()
        try Task.checkCancellation()
        running = true
        do {
            try startRecognition()
        } catch {
            running = false
            endRecognition()
            throw error
        }
        NovaLog.audio.info("Speech wake-word detector started")
    }

    @MainActor public func stop() async {
        running = false
        endRecognition()
        NovaLog.audio.info("Speech wake-word detector stopped")
    }

    private func ensureAuthorized() async throws {
        if SFSpeechRecognizer.authorizationStatus() == .authorized { return }
        let status = await withCheckedContinuation { (cont: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw NovaError.credentials("Speech recognition not authorized")
        }
    }

    private func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetooth])
            try session.setActive(true)
            guard let hfp = session.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) else {
                throw NovaError.audioSession("Connect your glasses as a Bluetooth hands-free device first")
            }
            try session.setPreferredInput(hfp)
            guard session.currentRoute.inputs.contains(where: { $0.uid == hfp.uid }) else {
                throw NovaError.audioSession("Glasses mic not active. Reconnect the glasses and try again")
            }
        } catch {
            throw NovaError.audioSession(String(describing: error))
        }
    }

    @MainActor private func startRecognition() throws {
        generation &+= 1
        let current = generation
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        self.request = request

        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NovaError.audioSession("The Bluetooth mic is not ready")
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        tapInstalled = true
        engine.prepare()
        do {
            try engine.start()
        } catch {
            throw NovaError.audioSession(String(describing: error))
        }

        task = recognizer?.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let ended = error != nil || result?.isFinal == true
            Task { @MainActor [weak self] in
                guard let self, self.running, self.generation == current else { return }
                if let text {
                    let intent = self.detector.detect(text)
                    if intent != .ignore, intent != .stop,
                       AVAudioSession.sharedInstance().currentRoute.inputs.contains(where: { $0.portType == .bluetoothHFP }) {
                        self.running = false
                        self.endRecognition()
                        self.detectionsCont.yield(())
                        return
                    }
                }
                if ended { self.restart() }
            }
        }
    }

    @MainActor private func endRecognition() {
        generation &+= 1
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        if engine.isRunning { engine.stop() }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
    }

    /// Restart the recognition task so listening stays always-on despite Apple's
    /// per-task duration limits.
    @MainActor private func restart() {
        endRecognition()
        let current = generation
        Task { @MainActor [weak self] in
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, self.running, self.generation == current else { return }
                do {
                    try self.configureSession()
                    try self.startRecognition()
                    return
                } catch {
                    // Generation only changes if recognition setup started.
                    // If so, clear the failed tap and schedule a fresh arm from UI.
                    if self.generation != current {
                        self.running = false
                        self.endRecognition()
                        return
                    }
                }
            }
        }
    }
}
#else
/// Non-iOS fallback: a listener that never fires, so the orchestrator falls back
/// to always-on streaming.
public final class SpeechWakeWordDetector: WakeWordListening, @unchecked Sendable {
    public let detections: AsyncStream<Void>
    public init(wakeWord: String = "Nova", locale: Locale = Locale(identifier: "en-US")) {
        self.detections = AsyncStream { $0.finish() }
    }
    public func start() async throws {}
    public func stop() async {}
}
#endif
