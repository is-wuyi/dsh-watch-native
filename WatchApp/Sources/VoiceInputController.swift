import Foundation
import AVFoundation
import Speech

/// Native microphone input for the watch composer. Uses Apple's Speech framework
/// and writes partial/final recognition text into the existing draft.
@MainActor
final class VoiceInputController: ObservableObject {
    @Published var isListening = false
    @Published var errorMessage: String?

    private let recognizer: SFSpeechRecognizer?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var baseText = ""
    private var onText: ((String) -> Void)?
    private var tapInstalled = false

    init() {
        self.recognizer = SFSpeechRecognizer(locale: Locale.current)
    }

    func start(baseText: String, onText: @escaping (String) -> Void) {
        guard !isListening else { return }
        self.baseText = baseText
        self.onText = onText
        errorMessage = nil
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                guard status == .authorized else {
                    self.errorMessage = "请在 iPhone 的“设置 → 隐私与安全性 → 语音识别”中允许 DSH"
                    return
                }
                self.requestMicrophonePermission()
            }
        }
    }

    func stop() {
        guard isListening else { return }
        finish()
    }

    private func requestMicrophonePermission() {
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                guard granted else {
                    self.errorMessage = "需要麦克风权限才能使用语音输入"
                    return
                }
                self.beginRecognition()
            }
        }
    }

    private func beginRecognition() {
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "语音识别当前不可用，请使用手表键盘听写"
            return
        }
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.record, mode: .default)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

            let newRequest = SFSpeechAudioBufferRecognitionRequest()
            newRequest.shouldReportPartialResults = true
            request = newRequest

            let inputNode = engine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            if tapInstalled {
                inputNode.removeTap(onBus: 0)
                tapInstalled = false
            }
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak newRequest] buffer, _ in
                newRequest?.append(buffer)
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            isListening = true

            task = recognizer.recognitionTask(with: newRequest) { [weak self] result, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let result {
                        let text = result.bestTranscription.formattedString
                        self.onText?(self.baseText.isEmpty ? text : self.baseText + text)
                        if result.isFinal {
                            self.finish()
                            return
                        }
                    }
                    if error != nil {
                        if self.isListening {
                            self.errorMessage = "语音识别中断，请重试"
                        }
                        self.finish()
                    }
                }
            }
        } catch {
            errorMessage = "无法开始语音输入：\(error.localizedDescription)"
            finish()
        }
    }

    private func finish() {
        engine.stop()
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        isListening = false
    }
}
