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
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 3) {
                    CompactVoiceWaveformView(levels: recorder.levels)
                    Text(timeText).font(.caption2.monospacedDigit()).fixedSize()
                }
                Text(timeText).font(.caption2.monospacedDigit()).minimumScaleFactor(0.7).lineLimit(1)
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
        HStack(alignment: .center, spacing: 1.5) {
            if levels.isEmpty {
                ForEach(0..<10, id: \.self) { _ in
                    Capsule()
                        .fill(Color.white.opacity(0.2))
                        .frame(width: 2, height: 3)
                }
            } else {
                ForEach(Array(levels.suffix(10).enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(Color.white.opacity(0.9))
                        .frame(width: 2, height: max(3, CGFloat(level) * 18))
                }
            }
        }
        .frame(width: 34, height: 20)
        .animation(.easeOut(duration: 0.08), value: levels.count)
    }
}
