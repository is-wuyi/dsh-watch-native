import Foundation
import SwiftUI
import UIKit
import ImageIO

struct WatchPendingImage: Identifiable, Equatable {
    let id = UUID()
    let data: Data
    let mediaType: String
    let name: String?
}

/// Stable identities preserve expanded rows across pagination and reconnects.
struct TranscriptRow: Identifiable {
    let id: String
    let event: DSHChatEvent

    private static func key(for event: DSHChatEvent, fallback: Int) -> String {
        if let seq = event.sessionSeq { return "s:\(seq)" }
        if let call = event.callId { return "c:\(call)" }
        if let message = event.messageId { return "m:\(message)" }
        if let seq = event.seq { return "e:\(seq)" }
        if let time = event.time { return "t:\(time)" }
        return "offset:\(fallback)"
    }

    static func make(_ events: [DSHChatEvent]) -> [TranscriptRow] {
        var rows: [TranscriptRow] = []
        var occurrences: [String: Int] = [:]
        for (index, event) in events.enumerated() {
            switch event.type {
            case "user/message", "assistant/message", "tool/call", "tool/result": break
            case "turn/end":
                guard let kind = event.reason?.turn?.kind, kind == "error" || kind == "aborted" else { continue }
            default: continue
            }
            let base = event.type + "/" + key(for: event, fallback: events.count - index)
            let ordinal = occurrences[base, default: 0]
            occurrences[base] = ordinal + 1
            rows.append(TranscriptRow(id: base + "#" + String(ordinal), event: event))
        }
        return rows
    }
}

@MainActor
final class ChatStore: ObservableObject {
    let client: DSHClient
    let sessionId: String

    @Published var title: String
    @Published var events: [DSHChatEvent] = [] {
        didSet { transcript = TranscriptRow.make(events) }
    }
    private(set) var transcript: [TranscriptRow] = []
    @Published var liveText = ""
    @Published var liveReasoning = ""
    @Published var liveAttemptId: String?
    @Published var running = false
    @Published var active = false
    @Published var queueCount = 0
    @Published var interactions: [DSHInteraction] = []
    @Published var presentedInteraction: DSHInteraction?
    @Published private(set) var remoteAttention: WatchAttention?
    @Published private(set) var runRevision = 0
    @Published var isConnecting = true
    @Published var hasOlder = false
    @Published var isLoadingOlder = false
    @Published var errorMessage: String?
    @Published var draft = ""
    @Published var pendingImages: [WatchPendingImage] = []
    @Published var sending = false
    @Published var stopping = false
    @Published var scrollTick = 0
    @Published var archived = false
    @Published var showModelPicker = false
    @Published var alertMessage: String?

    private var subscriptionId: String?
    private var pollTask: Task<Void, Never>?
    private var started = false

    init(client: DSHClient, sessionId: String, title: String) {
        self.client = client
        self.sessionId = sessionId
        self.title = title
    }

    func start() {
        guard !started else { return }
        started = true
        isConnecting = true
        pollTask = Task { [weak self] in
            await self?.run()
        }
    }

    func stopPolling() {
        started = false
        pollTask?.cancel()
        pollTask = nil
        if let subscriptionId {
            let client = client
            Task { await client.close(subscriptionId: subscriptionId) }
            self.subscriptionId = nil
        }
    }

    private func run() async {
        let watcherId = UUID().uuidString
        while !Task.isCancelled {
            do {
                isConnecting = true
                let opened = try await client.open(sessionId: sessionId, watcherId: watcherId)
                guard let newSubscriptionId = opened.subscriptionId, !newSubscriptionId.isEmpty else {
                    throw DSHClientError.server(status: 502, message: opened.state ?? "无法打开会话")
                }
                subscriptionId = newSubscriptionId
                isConnecting = false
                errorMessage = nil
                var after = 0
                while !Task.isCancelled {
                    let response = try await client.poll(subscriptionId: newSubscriptionId, after: after)
                    if let events = response.events { handle(events) }
                    after = response.after ?? after
                    if response.state != "open" { break }
                }
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                isConnecting = false
                errorMessage = error.localizedDescription
            }
            if Task.isCancelled { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    private func handle(_ incoming: [DSHChatEvent]) {
        for event in incoming {
            switch event.type {
            case "snapshot":
                runRevision &+= 1
                remoteAttention = nil
                events = event.events ?? []
                hasOlder = event.hasMore ?? false
                if let title = event.title, !title.isEmpty { self.title = title }
                if let live = event.live {
                    liveAttemptId = live.attemptId
                    liveText = live.text ?? ""
                    liveReasoning = live.reasoning ?? ""
                } else {
                    clearLive()
                }
                for nested in event.events ?? [] { handleInteractionEvent(nested) }
                scrollTick += 1
            case "user/message", "assistant/message", "tool/call", "tool/result":
                if let seq = event.sessionSeq, events.contains(where: { $0.sessionSeq == seq && $0.type == event.type }) {
                    continue
                }
                events.append(event)
                scrollTick += 1
            case "turn/start":
                if let seq = event.sessionSeq, events.contains(where: { $0.sessionSeq == seq && $0.type == event.type }) {
                    continue
                }
                events.append(event)
                runRevision &+= 1
                running = true
                if queueCount > 0 { queueCount -= 1 }
                scrollTick += 1
            case "turn/end":
                if let seq = event.sessionSeq, events.contains(where: { $0.sessionSeq == seq && $0.type == event.type }) {
                    continue
                }
                events.append(event)
                runRevision &+= 1
                remoteAttention = nil
                running = false
                clearLive()
                scrollTick += 1
            case "live-reset":
                liveAttemptId = event.attemptId
                liveText = event.text ?? ""
                liveReasoning = event.reasoning ?? ""
                scrollTick += 1
            case "live-delta":
                if liveAttemptId == nil { liveAttemptId = event.attemptId }
                liveText += event.text ?? ""
                liveReasoning += event.reasoning ?? ""
                scrollTick += 1
            case "live-clear":
                if liveAttemptId == event.attemptId || event.attemptId == nil {
                    clearLive()
                    scrollTick += 1
                }
            case "session-state":
                runRevision &+= 1
                running = event.running ?? false
                remoteAttention = interactions.isEmpty ? WatchAttention(event.pendingInput) : nil
                active = event.active ?? false
                queueCount = event.queueCount ?? 0
                if !running { clearLive() }
            case "interaction":
                handleInteractionEvent(event)
            case "interaction-resolved":
                guard let id = event.id else { continue }
                interactions.removeAll { $0.id == id }
                if presentedInteraction?.id == id {
                    presentedInteraction = nil
                    if let next = interactions.first { presentedInteraction = next }
                }
            case "error":
                errorMessage = event.error?.message ?? "会话出错"
            case "closed":
                errorMessage = "会话连接已关闭，正在重连…"
            default:
                break
            }
        }
    }

    private func handleInteractionEvent(_ event: DSHChatEvent) {
        guard let interaction = event.interactionValue(),
              interaction.sessionId == nil || interaction.sessionId == sessionId else { return }
        remoteAttention = nil
        if !interactions.contains(where: { $0.id == interaction.id }) {
            interactions.append(interaction)
        }
        if presentedInteraction == nil { presentedInteraction = interaction }
    }

    private func clearLive() {
        liveAttemptId = nil
        liveText = ""
        liveReasoning = ""
    }

    var canSend: Bool {
        !sending && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingImages.isEmpty)
    }

    func send(mode: DSHPromptMode, choice: WatchDelivery? = nil) async -> Bool {
        guard canSend else { return false }
        if let choice {
            guard choice.applies(to: runRevision, running: running), !isConnecting, errorMessage == nil else {
                alertMessage = "会话状态已变化，尚未发送。请检查草稿后再试。"
                return false
            }
        } else if running || mode == .steer {
            alertMessage = "任务状态已变化，请重新选择发送方式。"
            return false
        }
        let revision = runRevision
        let original = draft
        let sentIDs = Set(pendingImages.map(\.id))
        let images = pendingImages.map { image in
            DSHOutgoingImage(name: image.name, mediaType: image.mediaType, data: image.data.base64EncodedString())
        }
        sending = true
        defer { sending = false }
        do {
            try await client.prompt(sessionId: sessionId, text: original.trimmingCharacters(in: .whitespacesAndNewlines),
                                    images: images, mode: mode, timeZone: TimeZone.current.identifier)
            alertMessage = nil
            // Do not erase edits or late photo-picker results while awaiting the host.
            if draft == original { draft = "" }
            pendingImages.removeAll { sentIDs.contains($0.id) }
            if revision == runRevision {
                if choice == nil { queueCount = 0; running = true }
                else if mode == .queue { queueCount += 1 }
            }
            return true
        } catch {
            alertMessage = "草稿已保留。" + error.localizedDescription
            return false
        }
    }

    func cancelResponse() async {
        guard running, !stopping else { return }
        stopping = true
        defer { stopping = false }
        do {
            try await client.cancel(sessionId: sessionId)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func loadOlder() async {
        guard hasOlder, !isLoadingOlder else { return }
        let beforeSeq = events.compactMap { $0.sessionSeq }.min()
        guard let beforeSeq, beforeSeq > 0 else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            let response = try await client.page(sessionId: sessionId, beforeSeq: beforeSeq)
            let incoming = response.events ?? []
            var seen = Set(events.compactMap { $0.sessionSeq })
            var older: [DSHChatEvent] = []
            for event in incoming {
                if let seq = event.sessionSeq {
                    if seen.contains(seq) { continue }
                    seen.insert(seq)
                }
                older.append(event)
            }
            events = older + events
            hasOlder = response.hasMore ?? false
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func loadFullEvent(_ event: DSHChatEvent) async {
        guard let seq = event.sessionSeq, seq > 0 else { return }
        do {
            guard let full = try await client.fullEvent(sessionId: sessionId, sessionSeq: seq) else {
                alertMessage = "完整内容已不在服务器缓存中"
                return
            }
            if let index = events.firstIndex(where: { $0.sessionSeq == seq && $0.type == event.type }) {
                events[index] = full
            }
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func submitApproval(id: String, outcome: String) async -> Bool {
        do {
            try await client.submitApproval(id: id, outcome: outcome)
            interactions.removeAll { $0.id == id }
            if presentedInteraction?.id == id {
                presentedInteraction = nil
                if let next = interactions.first { presentedInteraction = next }
            }
            return true
        } catch {
            alertMessage = error.localizedDescription
            return false
        }
    }

    func submitQuestion(id: String, answers: [DSHAnswerRequest]) async -> Bool {
        do {
            try await client.submitQuestion(id: id, answers: answers)
            interactions.removeAll { $0.id == id }
            if presentedInteraction?.id == id {
                presentedInteraction = nil
                if let next = interactions.first { presentedInteraction = next }
            }
            return true
        } catch {
            alertMessage = error.localizedDescription
            return false
        }
    }

    func cancelQuestion(id: String) async -> Bool {
        do {
            try await client.cancelQuestion(id: id)
            interactions.removeAll { $0.id == id }
            if presentedInteraction?.id == id {
                presentedInteraction = nil
                if let next = interactions.first { presentedInteraction = next }
            }
            return true
        } catch {
            alertMessage = error.localizedDescription
            return false
        }
    }

    func rename(to newTitle: String) async -> Bool {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        do {
            try await client.rename(sessionId: sessionId, title: trimmed)
            title = trimmed
            return true
        } catch {
            alertMessage = error.localizedDescription
            return false
        }
    }

    func archiveSession() async -> Bool {
        do {
            try await client.archive(sessionId: sessionId)
            archived = true
            return true
        } catch {
            alertMessage = error.localizedDescription
            return false
        }
    }

    func addPendingImageData(_ data: Data, name: String? = nil) {
        guard pendingImages.count < 3 else {
            alertMessage = "最多添加 3 张图片"
            return
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            alertMessage = "无法读取图片"
            return
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1024
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            alertMessage = "图片处理失败"
            return
        }
        let image = UIImage(cgImage: thumbnail)
        guard let jpeg = image.jpegData(compressionQuality: 0.72) else {
            alertMessage = "图片处理失败"
            return
        }
        pendingImages.append(WatchPendingImage(data: jpeg, mediaType: "image/jpeg", name: name))
    }

    func removePendingImage(_ id: UUID) {
        pendingImages.removeAll { $0.id == id }
    }

    func translateReasoning(_ text: String) async -> DSHCOTTranslationResponse? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            let response = try await client.cotTranslate(text: trimmed)
            guard response.ok != false, let translated = response.text, !translated.isEmpty else {
                return nil
            }
            return response
        } catch {
            return nil
        }
    }

    func translateReasoningStream(_ text: String, onDelta: @escaping @MainActor (String) -> Void) async -> DSHCOTTranslationResponse? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            let response = try await client.cotTranslateStream(text: trimmed, onDelta: onDelta)
            guard response.ok != false, let translated = response.text, !translated.isEmpty else {
                return nil
            }
            return response
        } catch {
            return nil
        }
    }
}
