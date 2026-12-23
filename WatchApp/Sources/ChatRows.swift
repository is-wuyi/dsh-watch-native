import SwiftUI
import UIKit

struct WatchChatEventRow: View {
    let event: DSHChatEvent
    @EnvironmentObject private var store: ChatStore

    @ViewBuilder
    var body: some View {
        switch event.type {
        case "user/message":
            WatchMessageCard(role: "你", event: event, isUser: true)
        case "assistant/message":
            WatchMessageCard(role: "DSH", event: event, isUser: false)
        case "tool/call":
            WatchToolCallRow(event: event)
        case "tool/result":
            WatchToolResultRow(event: event)
        case "turn/end":
            WatchTurnEndRow(event: event)
        default:
            EmptyView()
        }
    }
}

struct WatchMessageCard: View {
    let role: String
    let event: DSHChatEvent
    let isUser: Bool
    @EnvironmentObject private var store: ChatStore

    private var reasoningBlocks: [String] {
        (event.content ?? []).filter { $0.type == "reasoning" }.compactMap { $0.text }.filter { !$0.isEmpty }
    }

    private var textBlocks: [String] {
        (event.content ?? []).filter { $0.type == "text" }.compactMap { $0.text }.filter { !$0.isEmpty }
    }

    private var imageBlocks: [DSHAttachment] {
        (event.content ?? []).compactMap { $0.type == "image" ? $0.attachment : nil }
    }

    private var fileBlocks: [DSHAttachment] {
        (event.content ?? []).compactMap { $0.type == "file" ? $0.attachment : nil }
    }

    private var timeText: String? {
        guard let time = event.time, time > 0 else { return nil }
        return WatchDateFormat.messageClock(time)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                if isUser {
                    Spacer(minLength: 0)
                    if event.interrupted == true {
                        Text("已中断")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    if let timeText {
                        Text(timeText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(role)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                } else {
                    Text(role)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.secondary)
                    if event.interrupted == true {
                        Text("已中断")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    if let timeText {
                        Text(timeText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
            }
            if !reasoningBlocks.isEmpty {
                WatchReasoningView(blocks: reasoningBlocks)
            }
            ForEach(imageBlocks) { attachment in
                WatchAttachmentImage(attachment: attachment)
            }
            ForEach(Array(textBlocks.enumerated()), id: \.offset) { _, text in
                WatchMarkdownText(text: text)
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(fileBlocks) { attachment in
                Label(attachment.name ?? "文件附件", systemImage: "doc")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if event.truncated == true {
                Button {
                    Task { await store.loadFullEvent(event) }
                } label: {
                    Label("查看完整内容", systemImage: "arrow.down.circle")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isUser ? Color.accentColor.opacity(0.16) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct WatchReasoningView: View {
    let blocks: [String]
    let allowsTranslation: Bool
    @EnvironmentObject private var store: ChatStore
    @State private var expanded = false
    @State private var translated: String?
    @State private var isTranslating = false
    @State private var showOriginal = false
    @State private var translationFailed = false
    @State private var translationDisabled = false

    init(blocks: [String], allowsTranslation: Bool = true) {
        self.blocks = blocks
        self.allowsTranslation = allowsTranslation
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                if expanded && allowsTranslation {
                    Task { await translateIfNeeded() }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                    Text("思考过程")
                        .font(.caption2.weight(.medium))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            if expanded {
                VStack(alignment: .leading, spacing: 5) {
                    if allowsTranslation, let translated, !showOriginal {
                        WatchMarkdownText(text: translated)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(blocks.enumerated()), id: \.offset) { _, text in
                            WatchMarkdownText(text: text)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if allowsTranslation {
                        HStack(spacing: 6) {
                            if isTranslating {
                                ProgressView().controlSize(.mini)
                                Text("正在翻译…")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            } else if translated != nil {
                                Button(showOriginal ? "查看译文" : "查看原文") {
                                    showOriginal.toggle()
                                }
                                .font(.caption2)
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                            } else if translationDisabled {
                                Text("思考过程翻译未启用")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            } else if translationFailed {
                                Button {
                                    Task { await translateIfNeeded(force: true) }
                                } label: {
                                    Label("翻译失败，点此重试", systemImage: "arrow.clockwise")
                                        .font(.caption2)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.orange)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 2)
                }
            }
        }
    }

    @MainActor
    private func translateIfNeeded(force: Bool = false) async {
        guard allowsTranslation else { return }
        if !force, translated != nil || isTranslating { return }
        guard !blocks.isEmpty else { return }
        isTranslating = true
        translationFailed = false
        translationDisabled = false
        let response = await store.translateReasoning(blocks.joined(separator: "\n\n"))
        isTranslating = false
        if let response, response.disabled == true {
            translationDisabled = true
            return
        }
        if let response, let text = response.text, !text.isEmpty {
            translated = text
            showOriginal = false
        } else {
            translationFailed = true
        }
    }
}

struct WatchMarkdownText: View {
    let text: String

    var body: some View {
        if let attributed = try? AttributedString(markdown: text, options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            Text(attributed)
        } else {
            Text(text)
        }
    }
}

struct WatchToolCallRow: View {
    let event: DSHChatEvent
    @EnvironmentObject private var store: ChatStore
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.name ?? "工具调用")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        if let preview = event.preview, !preview.isEmpty {
                            Text(preview)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(expanded ? nil : 1)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)
            if expanded {
                if let arguments = event.arguments, !arguments.isEmpty {
                    Text(arguments)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                if event.argumentsTruncated == true {
                    Button("查看完整内容") { Task { await store.loadFullEvent(event) } }
                        .font(.caption2)
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct WatchToolResultRow: View {
    let event: DSHChatEvent
    @EnvironmentObject private var store: ChatStore
    @State private var expanded = false

    private var texts: [String] {
        (event.content ?? []).filter { $0.type == "text" }.compactMap { $0.text }.filter { !$0.isEmpty }
    }

    private var images: [DSHAttachment] {
        (event.content ?? []).compactMap { $0.type == "image" ? $0.attachment : nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: event.isError == true ? "exclamationmark.triangle" : "terminal")
                        .font(.caption)
                        .foregroundStyle(event.isError == true ? .red : .secondary)
                    Text(event.isError == true ? "工具执行失败" : "工具结果")
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)
            if event.truncated == true && !expanded {
                Text(texts.first ?? "")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if expanded {
                if let errorMessage = event.errorMessage, !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
                ForEach(images) { attachment in
                    WatchAttachmentImage(attachment: attachment)
                }
                ForEach(Array(texts.enumerated()), id: \.offset) { _, text in
                    WatchMarkdownText(text: text)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(event.isError == true ? .red.opacity(0.9) : .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if event.truncated == true {
                    Button("查看完整内容") { Task { await store.loadFullEvent(event) } }
                        .font(.caption2)
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct WatchTurnEndRow: View {
    let event: DSHChatEvent

    var body: some View {
        if let reason = event.reason?.turn, let kind = reason.kind, kind == "error" || kind == "aborted" {
            HStack(spacing: 5) {
                Image(systemName: kind == "error" ? "exclamationmark.triangle" : "stop.circle")
                Text(kind == "error" ? (reason.message ?? "生成失败") : "已停止生成")
                    .lineLimit(3)
            }
            .font(.caption2)
            .foregroundStyle(kind == "error" ? .red : .orange)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
        }
    }
}

struct WatchLiveMessageView: View {
    @EnvironmentObject private var store: ChatStore

    var body: some View {
        if !store.liveText.isEmpty || !store.liveReasoning.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("DSH")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                if !store.liveReasoning.isEmpty {
                    WatchReasoningView(blocks: [store.liveReasoning], allowsTranslation: false)
                }
                if !store.liveText.isEmpty {
                    WatchMarkdownText(text: store.liveText)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if store.running {
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.mini)
                        Text("正在生成…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if store.running {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("正在思考…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
        }
    }
}

struct WatchAttachmentImage: View {
    let attachment: DSHAttachment
    @EnvironmentObject private var store: ChatStore
    @State private var image: UIImage?
    @State private var failed = false
    @State private var fullScreen = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 180, maxHeight: 150, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .onTapGesture { fullScreen = true }
            } else if failed {
                Label("图片加载失败", systemImage: "photo.badge.exclamationmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .frame(height: 48)
            }
        }
        .task(id: attachment.attachmentId) { await load() }
        .fullScreenCover(isPresented: $fullScreen) {
            ZStack {
                Color.black.ignoresSafeArea()
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(2)
                }
            }
            .onTapGesture { fullScreen = false }
        }
    }

    private func load() async {
        guard image == nil, !failed else { return }
        do {
            let payload = try await store.client.attachmentData(sessionId: store.sessionId, attachment: attachment)
            if let uiImage = UIImage(data: payload.data) {
                image = uiImage
            } else {
                failed = true
            }
        } catch {
            failed = true
        }
    }
}
