import Foundation
import Observation
import Speech
import AVFoundation

/// On-device dictation for the composer.
///
/// Hermes Desktop sends the recording to the gateway (`POST /api/audio/transcribe`)
/// so the same provider runs on both platforms. On a phone, Apple's own
/// recognizer is the better default: it is on-device, starts instantly and
/// costs nothing. The gateway path is used when the person prefers it
/// (settings › 語音 › 語音輸入來源).
@MainActor
@Observable
final class DictationController: NSObject {

    enum Source: String, CaseIterable, Identifiable {
        case onDevice = "裝置端"
        case server = "伺服器端"

        var id: String { rawValue }
    }

    enum State: Equatable {
        case idle
        case requestingPermission
        case listening
        case transcribing
        case unavailable(String)
    }

    private(set) var state: State = .idle
    private(set) var transcript: String = ""
    /// Partial text while the recogniser is still running.
    private(set) var partial: String = ""

    var source: Source = .onDevice
    var language: String = "zh-TW"

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-TW"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let engine = AVAudioEngine()

    var isListening: Bool { state == .listening }

    // MARK: - Lifecycle

    func start() async {
        switch state {
        case .listening, .transcribing:
            stop()
            return
        default:
            break
        }

        let granted = await requestAuthorization()
        guard granted else {
            state = .unavailable("需要麥克風與語音辨識權限才能使用語音輸入。")
            return
        }

        transcript = ""
        partial = ""
        state = .listening
        beginListening()
    }

    func stop() {
        if audioEngineIsRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        state = .idle
    }

    func reset() {
        transcript = ""
        partial = ""
    }

    // MARK: - Audio

    private var audioEngineIsRunning: Bool {
        engine.isRunning
    }

    private func beginListening() {
        guard let recognizer, recognizer.isAvailable else {
            state = .unavailable("這個語言的語音辨識目前無法使用。")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.request = request

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            _ = self
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            state = .unavailable("無法啟動麥克風：\(error.localizedDescription)")
            return
        }

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    if result.isFinal {
                        self.transcript = text
                        self.partial = ""
                        self.stop()
                    } else {
                        self.partial = text
                    }
                }
                if error != nil {
                    self.stop()
                }
            }
        }
    }

    // MARK: - Permissions

    private func requestAuthorization() async -> Bool {
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else { return false }

        let micStatus = await AVAudioApplication.requestRecordPermission()
        return micStatus
    }
}
