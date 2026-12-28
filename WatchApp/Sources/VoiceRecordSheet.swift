import SwiftUI
import Foundation

/// Compact in-composer voice bar (replaces the modal recording sheet).
struct VoiceInputBar: View {
    let client: DSHClient
    let onText: (String) -> Void
    let onClose: () -> Void

    @StateObject private var recorder = VoiceInputController()
    @State private var phase: Phase = .starting
    @State private var recordedURL: URL?
    @State private var errorMessage: String?
    @State private var workTask: Task<Void, Never>?

    private enum Phase: Equatable {
        case starting, recording, transcribing, failed
    }

    var body: some View {
        HStack(spacing: 2) {
            leading
            Spacer(minLength: 2)
            controls
        }
        .padding(.leading, 10)
        .frame(height: 36)
        .chatGlass(interactive: false)
        .frame(height: 44)
        #if WATCH_LAYOUT_SAMPLE
        .task {
            phase = .recording
            recorder.elapsed = 12
            recorder.levels = [0.23, 0.5, 0.82, 0.3, 0.7, 1.0, 0.45, 0.28, 0.62, 0.18]
        }
        #else
        .task { await begin() }
        #endif
        .onChange(of: recorder.elapsed) { _, elapsed in
            if phase == .recording, elapsed >= 60 {
                workTask?.cancel()
                workTask = Task { await finishRecording() }
            }
        }
        .onDisappear {
            workTask?.cancel()
            workTask = nil
            recorder.cancel()
            if let recordedURL {
                try? FileManager.default.removeItem(at: recordedURL)
            }
        }
    }

    @ViewBuilder
    private var leading: some View {
        switch phase {
        case .starting:
            ProgressView().controlSize(.mini).scaleEffect(0.6)
            Text("准备…")
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .recording:
            HStack(spacing: 3) {
                CompactVoiceWaveformView(levels: recorder.levels)
                Text(timeText)
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1)
            }
        case .transcribing:
            ProgressView().controlSize(.mini).scaleEffect(0.6)
            Text("识别中…")
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(.orange)
            Text(errorMessage ?? "识别失败")
                .font(.caption2)
                .foregroundStyle(.orange)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch phase {
        case .starting:
            iconButton("xmark", label: "取消语音输入") { close() }
        case .recording:
            iconButton("xmark", label: "取消录音") { close() }
            Button {
                workTask?.cancel()
                workTask = Task { await finishRecording() }
            } label: {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.85), lineWidth: 1.5)
                        .frame(width: 24, height: 24)
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(Color.red)
                        .frame(width: 9, height: 9)
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("停止录音")
        case .transcribing:
            iconButton("xmark", label: "取消识别") { close() }
        case .failed:
            Button {
                retry()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .background(Color.white.opacity(0.12), in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityLabel("重试")
            iconButton("xmark", label: "关闭语音输入") { close() }
        }
    }

    private func iconButton(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(Color.white.opacity(0.12), in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel(label)
    }

    private var timeText: String {
        let seconds = max(0, Int(recorder.elapsed.rounded(.down)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    @MainActor
    private func begin() async {
        phase = .starting
        errorMessage = nil
        if let recordedURL {
            try? FileManager.default.removeItem(at: recordedURL)
            self.recordedURL = nil
        }
        let started = await recorder.start()
        if Task.isCancelled {
            recorder.cancel()
            return
        }
        if started {
            phase = .recording
        } else {
            errorMessage = recorder.errorMessage ?? "无法开始录音"
            phase = .failed
        }
    }

    @MainActor
    private func finishRecording() async {
        guard phase == .recording else { return }
        phase = .transcribing
        errorMessage = nil
        guard let url = recorder.stop() else {
            errorMessage = "录音失败"
            phase = .failed
            return
        }
        recordedURL = url
        await transcribe(url)
    }

    @MainActor
    private func transcribe(_ url: URL) async {
        phase = .transcribing
        errorMessage = nil
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            if Task.isCancelled { return }
            errorMessage = "读取录音失败"
            phase = .failed
            return
        }
        guard !data.isEmpty else {
            errorMessage = "录音内容为空"
            phase = .failed
            return
        }
        do {
            let response = try await client.speechTranscribe(audioBase64: data.base64EncodedString())
            if Task.isCancelled { return }
            let text = response.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else {
                errorMessage = "没有识别到语音，请重试"
                phase = .failed
                return
            }
            try? FileManager.default.removeItem(at: url)
            onText(text)
            onClose()
        } catch {
            if Task.isCancelled { return }
            errorMessage = error.localizedDescription
            phase = .failed
        }
    }

    @MainActor
    private func retry() {
        workTask?.cancel()
        if let recordedURL, FileManager.default.fileExists(atPath: recordedURL.path) {
            workTask = Task { await transcribe(recordedURL) }
        } else {
            workTask = Task { await begin() }
        }
    }

    @MainActor
    private func close() {
        workTask?.cancel()
        workTask = nil
        recorder.cancel()
        if let recordedURL {
            try? FileManager.default.removeItem(at: recordedURL)
            self.recordedURL = nil
        }
        onClose()
    }
}

struct CompactVoiceWaveformView: View {
    let levels: [Double]

    var body: some View {
        // Shrink the bars, never drop the waveform to make room for the timer.
        let samples = Array(levels.suffix(8))
        HStack(alignment: .center, spacing: 1.2) {
            ForEach(0..<8, id: \.self) { index in
                let sample = index + samples.count - 8
                let level = sample < 0 ? 0 : min(1, max(0, samples[sample]))
                Capsule()
                    .fill(.white.opacity(sample < 0 ? 0.3 : 0.9))
                    .frame(maxWidth: 2.3)
                    .frame(height: max(3, CGFloat(level) * 18))
            }
        }
        .frame(minWidth: 16, idealWidth: 26, maxWidth: 27)
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}
