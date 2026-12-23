import SwiftUI
import Foundation

struct VoiceRecordSheet: View {
    let client: DSHClient
    let onText: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var recorder = VoiceInputController()
    @State private var phase: Phase = .starting
    @State private var recordedURL: URL?
    @State private var errorMessage: String?

    private enum Phase: Equatable {
        case starting, recording, transcribing, failed
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button("取消") { cancel() }
                    .font(.footnote)
                Spacer()
                Text(formattedTime)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            VoiceWaveformView(levels: recorder.levels)
            Text(statusText)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 6)
            Spacer(minLength: 0)
            controls
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.black)
        .task { await begin() }
    }

    private var formattedTime: String {
        let seconds = max(0, Int(recorder.elapsed.rounded(.down)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private var statusText: String {
        switch phase {
        case .starting: return "正在准备麦克风…"
        case .recording: return "录音中，点下方按钮结束"
        case .transcribing: return "正在识别语音…"
        case .failed: return errorMessage ?? "语音识别失败"
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch phase {
        case .starting:
            ProgressView()
                .padding(.vertical, 8)
        case .recording:
            Button {
                Task { await finishRecording() }
            } label: {
                ZStack {
                    Circle()
                        .stroke(Color.white, lineWidth: 3)
                        .frame(width: 56, height: 56)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.red)
                        .frame(width: 22, height: 22)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("停止录音")
            .padding(.vertical, 2)
        case .transcribing:
            VStack(spacing: 5) {
                ProgressView()
                Text("识别中…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        case .failed:
            VStack(spacing: 6) {
                if let recordedURL, FileManager.default.fileExists(atPath: recordedURL.path) {
                    Button("重试识别") {
                        Task { await transcribe(recordedURL) }
                    }
                    .buttonStyle(.bordered)
                }
                Button("重新录音") {
                    Task { await restart() }
                }
                .buttonStyle(.bordered)
            }
            .padding(.vertical, 2)
        }
    }

    @MainActor
    private func begin() async {
        phase = .starting
        errorMessage = nil
        recordedURL = nil
        let started = await recorder.start()
        if started {
            phase = .recording
        } else {
            errorMessage = recorder.errorMessage ?? "无法开始录音"
            phase = .failed
        }
    }

    @MainActor
    private func finishRecording() async {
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
            let text = response.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else {
                errorMessage = "没有识别到语音，请再试一次"
                phase = .failed
                return
            }
            try? FileManager.default.removeItem(at: url)
            onText(text)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
            phase = .failed
        }
    }

    @MainActor
    private func restart() async {
        if let recordedURL {
            try? FileManager.default.removeItem(at: recordedURL)
            self.recordedURL = nil
        }
        recorder.cancel()
        await begin()
    }

    @MainActor
    private func cancel() {
        recorder.cancel()
        if let recordedURL {
            try? FileManager.default.removeItem(at: recordedURL)
        }
        dismiss()
    }
}

struct VoiceWaveformView: View {
    let levels: [Double]

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            if levels.isEmpty {
                ForEach(0..<24, id: \.self) { _ in
                    Capsule()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 2, height: 4)
                }
            } else {
                ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(Color.white.opacity(0.9))
                        .frame(width: 2, height: max(4, CGFloat(level) * 44))
                }
            }
        }
        .frame(height: 48)
        .animation(.easeOut(duration: 0.08), value: levels.count)
    }
}
