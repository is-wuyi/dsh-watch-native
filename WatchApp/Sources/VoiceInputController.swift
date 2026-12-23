import Foundation
import AVFoundation

/// Records a 16 kHz mono PCM16 WAV on the watch. Transcription itself is done
/// by the DSH Host speech service (via our bridge); watchOS has no Speech framework.
@MainActor
final class VoiceInputController: ObservableObject {
    @Published var isRecording = false
    @Published var elapsed: TimeInterval = 0
    @Published var levels: [Double] = []
    @Published var errorMessage: String?

    private var recorder: AVAudioRecorder?
    private var levelTask: Task<Void, Never>?
    private var currentURL: URL?

    func start() async -> Bool {
        errorMessage = nil
        levels = []
        elapsed = 0
        if isRecording { cancel() }

        let granted = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        guard granted else {
            errorMessage = "需要麦克风权限才能在手表上录音"
            return false
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let url = FileManager.default.temporaryDirectory.appendingPathComponent("dsh-voice-\(UUID().uuidString).wav")
            let settings: [String: Any] = [
                AVFormatIDKey: 1819304813, // kAudioFormatLinearPCM ('lpcm'); AudioToolbox module is unavailable on watchOS
                AVSampleRateKey: 16000.0,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let newRecorder = try AVAudioRecorder(url: url, settings: settings)
            newRecorder.isMeteringEnabled = true
            guard newRecorder.prepareToRecord(), newRecorder.record() else {
                errorMessage = "无法开始录音"
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                return false
            }
            recorder = newRecorder
            currentURL = url
            isRecording = true
            startMetering()
            return true
        } catch {
            errorMessage = "无法开始录音：\(error.localizedDescription)"
            return false
        }
    }

    func stop() -> URL? {
        levelTask?.cancel()
        levelTask = nil
        guard let recorder else { return nil }
        recorder.stop()
        self.recorder = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return currentURL
    }

    func cancel() {
        levelTask?.cancel()
        levelTask = nil
        if let recorder {
            recorder.stop()
            self.recorder = nil
        }
        if isRecording || currentURL != nil {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        isRecording = false
        if let currentURL {
            try? FileManager.default.removeItem(at: currentURL)
            self.currentURL = nil
        }
        elapsed = 0
        levels = []
    }

    private func startMetering() {
        levelTask?.cancel()
        levelTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 70_000_000)
                guard let self, let recorder = self.recorder, recorder.isRecording else { continue }
                recorder.updateMeters()
                let power = recorder.averagePower(forChannel: 0)
                let normalized = max(0.0, min(1.0, Double((power + 50.0) / 50.0)))
                self.elapsed = recorder.currentTime
                self.levels.append(normalized)
                if self.levels.count > 32 {
                    self.levels.removeFirst(self.levels.count - 32)
                }
            }
        }
    }
}
