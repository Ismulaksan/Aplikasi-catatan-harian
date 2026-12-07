import Foundation
import Speech
import AVFoundation
import DayNoteCore

public enum VoiceConversationState: String, Sendable {
    case idle, listening, processing, speaking, error
}

/// Two-way in-app Voice Assistant using Speech Framework + AVFoundation (spec §16).
/// Features:
/// - Locale availability check for Bahasa Indonesia (`id-ID`) and English (`en-US`)
/// - Real-time Speech-to-Text with audio level metering & silence-based Voice Activity Detection (VAD)
/// - Natural Text-to-Speech with adjustable speaking rate and adaptive language
/// - Audio buffers are processed in memory only; recordings are NEVER saved permanently by default.
@MainActor
public final class VoiceAssistantService: NSObject, ObservableObject {
    @Published public private(set) var state: VoiceConversationState = .idle
    @Published public private(set) var liveTranscript: String = ""
    @Published public private(set) var audioLevel: Double = 0
    @Published public private(set) var activeLocaleIdentifier: String = "id-ID"
    @Published public private(set) var isLocaleSupportedOnDevice: Bool = false
    @Published public private(set) var errorMessage: String?

    private var audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()
    private var silenceTask: Task<Void, Never>?
    private var onFinalTranscript: ((String) -> Void)?

    public override init() {
        super.init()
        synthesizer.delegate = self
        checkLocaleSupport(for: .indonesian)
    }

    public func checkLocaleSupport(for language: AppLanguage) {
        let localeID = language.localeIdentifier
        activeLocaleIdentifier = localeID
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID))
        isLocaleSupportedOnDevice = recognizer?.isAvailable ?? false
    }

    public func requestPermissions() async -> Bool {
        let speechOK = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
        guard speechOK else {
            errorMessage = "Speech recognition permission is required for Voice Assistant."
            state = .error
            return false
        }
        #if os(iOS)
        let micOK = await AVAudioApplication.requestRecordPermission()
        guard micOK else {
            errorMessage = "Microphone permission is required for Voice Assistant."
            state = .error
            return false
        }
        #endif
        return true
    }

    public func startListening(language: AppLanguage, onComplete: @escaping (String) -> Void) async {
        stopSpeaking()
        stopListening(triggerCallback: false)

        guard await requestPermissions() else { return }

        let locale = Locale(identifier: language.localeIdentifier)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            errorMessage = language == .indonesian
                ? "Pengenalan suara untuk Bahasa Indonesia belum tersedia di perangkat ini. Periksa koneksi atau ganti bahasa di Settings → Siri & Voice."
                : "Speech recognition for \(language.displayName) is not currently available on this device."
            state = .error
            return
        }

        activeLocaleIdentifier = language.localeIdentifier
        isLocaleSupportedOnDevice = true
        onFinalTranscript = onComplete
        liveTranscript = ""
        errorMessage = nil

        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            #endif

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition {
                request.requiresOnDeviceRecognition = false // allows best accuracy while preferring on-device when supported
            }
            recognitionRequest = request

            let inputNode = audioEngine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                request.append(buffer)
                let rms = Self.computeRMS(buffer: buffer)
                Task { @MainActor [weak self] in
                    self?.audioLevel = rms
                }
            }

            audioEngine.prepare()
            try audioEngine.start()
            state = .listening

            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let result {
                        self.liveTranscript = result.bestTranscription.formattedString
                        self.resetSilenceTimer()
                        if result.isFinal {
                            self.stopListening(triggerCallback: true)
                        }
                    } else if let error, self.state == .listening {
                        self.errorMessage = error.localizedDescription
                        self.stopListening(triggerCallback: !self.liveTranscript.trimmed.isEmpty)
                    }
                }
            }
        } catch {
            errorMessage = "Could not start microphone: \(error.localizedDescription)"
            state = .error
            stopListening(triggerCallback: false)
        }
    }

    public func stopListening(triggerCallback: Bool) {
        silenceTask?.cancel()
        silenceTask = nil

        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        audioLevel = 0

        let final = liveTranscript.trimmed
        let callback = onFinalTranscript
        onFinalTranscript = nil

        if triggerCallback, !final.isEmpty {
            state = .processing
            callback?(final)
        } else if state == .listening {
            state = .idle
        }
    }

    public func speak(_ text: String, language: AppLanguage, rate: Double = 0.5, enabled: Bool = true) {
        guard enabled, !text.trimmed.isEmpty else {
            state = .idle
            return
        }
        stopSpeaking()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language.localeIdentifier)
        let normalizedRate = Float(min(max(rate, 0.3), 0.65))
        utterance.rate = normalizedRate
        utterance.pitchMultiplier = 1.0
        state = .speaking
        synthesizer.speak(utterance)
    }

    public func stopSpeaking() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        if state == .speaking { state = .idle }
    }

    private func resetSilenceTimer() {
        silenceTask?.cancel()
        silenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000) // 1.8s silence VAD auto-commit
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if self?.state == .listening, !(self?.liveTranscript.trimmed.isEmpty ?? true) {
                    self?.stopListening(triggerCallback: true)
                }
            }
        }
    }

    private nonisolated static func computeRMS(buffer: AVAudioPCMBuffer) -> Double {
        guard let channel = buffer.floatChannelData?[0] else { return 0 }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return 0 }
        var sum: Float = 0
        for i in 0 ..< frames { sum += channel[i] * channel[i] }
        let rms = sqrt(sum / Float(frames))
        return min(1.0, Double(rms) * 8.0)
    }
}

extension VoiceAssistantService: AVSpeechSynthesizerDelegate {
    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            if self?.state == .speaking { self?.state = .idle }
        }
    }
}
