#if os(iOS)
import AVFoundation
import Foundation
import OllamaCompanionCore
import Speech
import UIKit
import UniformTypeIdentifiers

/// Datenschutzfreundliches Kopieren in die Zwischenablage (`DSGVO Art. 25`):
/// Deaktiviert Universal-Clipboard-Synchronisation (`.localOnly: true`) und setzt ein Ablaufdatum (`120 s`).
public enum SensitivePasteboard {
    public static func copyText(_ text: String, expirationSeconds: TimeInterval = 120) {
        let item: [String: Any] = [UTType.plainText.identifier: text]
        let options: [UIPasteboard.OptionsKey: Any] = [
            .localOnly: true,
            .expirationDate: Date().addingTimeInterval(expirationSeconds)
        ]
        UIPasteboard.general.setItems([item], options: options)
    }
}

private struct UncheckedAudioRequestBox: @unchecked Sendable {
    let request: SFSpeechAudioBufferRecognitionRequest
}

/// On-Device-bevorzugte Spracheingabe (`requiresOnDeviceRecognition = true` als Privacy by Default)
/// sowie barrierefreie deutsche Sprachausgabe (`AVSpeechSynthesizer`) mit Markdown-Bereinigung.
@MainActor
public final class IOSSpeechController: NSObject, ObservableObject, @preconcurrency AVSpeechSynthesizerDelegate {
    @Published public private(set) var isRecordingDictation: Bool = false
    @Published public private(set) var speakingTargetId: String?
    @Published public private(set) var speechErrorMessage: String?

    private let synthesizer = AVSpeechSynthesizer()
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "de-DE"))

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    public func speakMarkdown(targetId: String, markdown: String) {
        stopSpeaking()
        let cleaned = SpeechMarkdownSanitizer.sanitizeForSpeech(markdown)
        guard !cleaned.isEmpty else { return }

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)

        let utterance = AVSpeechUtterance(string: cleaned)
        utterance.voice = AVSpeechSynthesisVoice(language: "de-DE")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        speakingTargetId = targetId
        synthesizer.speak(utterance)
    }

    public func toggleSpeakMarkdown(targetId: String, markdown: String) {
        if speakingTargetId == targetId {
            stopSpeaking()
        } else {
            speakMarkdown(targetId: targetId, markdown: markdown)
        }
    }

    public func stopSpeaking() {
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        speakingTargetId = nil
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.speakingTargetId = nil
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.speakingTargetId = nil
        }
    }

    public func toggleDictation(
        preferOfflineSpeech: Bool,
        onTranscript: @escaping @MainActor (String) -> Void
    ) {
        if isRecordingDictation {
            stopDictation()
            return
        }

        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            Task { @MainActor in
                guard let self else { return }
                guard authStatus == .authorized else {
                    self.speechErrorMessage = "Spracherkennungs-Berechtigung wurde nicht erteilt."
                    return
                }
                let micGranted = await AVAudioApplication.requestRecordPermission()
                guard micGranted else {
                    self.speechErrorMessage = "Mikrofon-Berechtigung wurde nicht erteilt."
                    return
                }
                self.startDictationSession(preferOfflineSpeech: preferOfflineSpeech, onTranscript: onTranscript)
            }
        }
    }

    public func stopDictation() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        isRecordingDictation = false
    }

    private func startDictationSession(
        preferOfflineSpeech: Bool,
        onTranscript: @escaping @MainActor (String) -> Void
    ) {
        stopDictation()
        stopSpeaking()
        speechErrorMessage = nil

        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            speechErrorMessage = "Spracherkennung ist auf diesem Gerät aktuell nicht verfügbar."
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if preferOfflineSpeech && recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.recognitionRequest = request

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

            let inputNode = audioEngine.inputNode
            let recordingFormat = inputNode.outputFormat(forBus: 0)
            let requestBox = UncheckedAudioRequestBox(request: request)
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
                requestBox.request.append(buffer)
            }

            audioEngine.prepare()
            try audioEngine.start()
            isRecordingDictation = true

            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let formattedText = result?.bestTranscription.formattedString
                let shouldStop = (error != nil) || (result?.isFinal == true)
                Task { @MainActor in
                    guard let self else { return }
                    if let formattedText, !formattedText.isEmpty {
                        onTranscript(formattedText)
                    }
                    if shouldStop {
                        self.stopDictation()
                    }
                }
            }
        } catch {
            speechErrorMessage = "Diktat konnte nicht gestartet werden: \(error.localizedDescription)"
            stopDictation()
        }
    }
}
#endif
