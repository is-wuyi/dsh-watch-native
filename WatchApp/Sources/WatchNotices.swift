import Foundation

/// One local, in-memory notice. Message bodies are never stored: a reply keeps
/// only a short, bounded excerpt, and nothing is written to disk.
struct WatchNotice: Identifiable, Equatable {
    enum Kind: Equatable, Hashable {
        case approval
        case question
        case reply
        case started
        case ended

        var label: String {
            switch self {
            case .approval: return "待审批"
            case .question: return "待回答"
            case .reply: return "新回复"
            case .started: return "开始运行"
            case .ended: return "已结束"
            }
        }

        var isPending: Bool {
            self == .approval || self == .question
        }
    }

    let id: String
    let sessionID: String
    var title: String
    let kind: Kind
    var detail: String?
    var isRead: Bool
    let sequence: Int
}

/// Local notice center for the watch app. It records changes while the app is
/// connected, never persists notices or message bodies, and makes no promise
/// about delivery while the app is closed.
struct WatchNotices {
    static let maxHistory = 30
    private static let maxSeenKeys = 256
    private static let previewLimit = 60

    /// Newest first. Pending approvals and questions stay until they resolve.
    private(set) var notices: [WatchNotice] = []

    private var sessions: [String: SessionTrack] = [:]
    private var didBaseline = false
    private var nextSequence = 0

    init() {}

    var unreadCount: Int {
        notices.reduce(0) { $0 + ($1.isRead ? 0 : 1) }
    }

    var isEmpty: Bool { notices.isEmpty }

    // MARK: - Reading state

    mutating func markRead(_ id: WatchNotice.ID) {
        guard let index = notices.firstIndex(where: { $0.id == id }), !notices[index].isRead else { return }
        notices[index].isRead = true
    }

    mutating func markRead(sessionID: String) {
        for index in notices.indices where notices[index].sessionID == sessionID {
            notices[index].isRead = true
        }
    }

    mutating func markAllRead() {
        for index in notices.indices {
            notices[index].isRead = true
        }
    }

    /// Full reset for sign-out or a changed server.
    mutating func clear() {
        self = WatchNotices()
    }

    /// Forget one session and its notices, for example after it was archived.
    mutating func clear(sessionID: String) {
        notices.removeAll { $0.sessionID == sessionID }
        sessions.removeValue(forKey: sessionID)
    }

    /// Interaction IDs are scoped to the old poll subscription. A fresh
    /// passive status read may report the pending request as a remote hint.
    mutating func disconnected(sessionID: String) {
        guard var track = sessions[sessionID] else { return }
        track.interactions.removeAll()
        track.hints.removeAll()
        reconcilePending(&track, sessionID: sessionID, title: track.title)
        sessions[sessionID] = track
    }

    // MARK: - Home / status snapshot

    /// `states` is the current status map. The first call establishes a baseline:
    /// existing history never produces run notices, but current pending approvals
    /// and questions are recorded. Later calls record only incremental changes.
    mutating func refresh(home: DSHHome, states: [String: DSHSessionStatus]) {
        let first = !didBaseline
        didBaseline = true

        var byID: [String: DSHSession] = [:]
        var order: [String] = []
        for workspace in home.workspaces {
            for session in workspace.sessions where byID[session.id] == nil {
                byID[session.id] = session
                order.append(session.id)
            }
        }
        for session in home.ungrouped ?? [] where byID[session.id] == nil {
            byID[session.id] = session
            order.append(session.id)
        }
        let present = Set(order)

        for id in Array(sessions.keys) where !present.contains(id) {
            sessions.removeValue(forKey: id)
        }
        notices.removeAll { !present.contains($0.sessionID) }

        for id in order {
            guard let session = byID[id] else { continue }
            let title = session.effectiveTitle
            let status = states[id]
            let running = status?.running ?? session.running
            let hints = Self.hintKinds(from: status?.pendingInput)

            if var track = sessions[id] {
                track.title = title
                updateTitles(sessionID: id, title: title)
                track.hints = hints
                reconcilePending(&track, sessionID: id, title: title)

                if running {
                    if !track.runActive {
                        track.runActive = true
                        track.runCycle += 1
                        track.endedRecorded = false
                        insertNotice(id: Self.runNoticeID(sessionID: id, phase: "start", key: nil, cycle: track.runCycle),
                                     sessionID: id, title: title, kind: .started, detail: nil, isRead: false)
                    }
                } else if track.runActive {
                    track.runActive = false
                    if !track.endedRecorded {
                        track.endedRecorded = true
                        insertNotice(id: Self.runNoticeID(sessionID: id, phase: "end", key: nil, cycle: track.runCycle),
                                     sessionID: id, title: title, kind: .ended, detail: nil, isRead: false)
                    }
                }
                sessions[id] = track
            } else {
                var track = SessionTrack(title: title)
                track.hints = hints
                reconcilePending(&track, sessionID: id, title: title)
                track.runActive = running
                track.runCycle = running ? 1 : 0
                track.endedRecorded = false
                if running && !first {
                    insertNotice(id: Self.runNoticeID(sessionID: id, phase: "start", key: nil, cycle: track.runCycle),
                                 sessionID: id, title: title, kind: .started, detail: nil, isRead: false)
                }
                sessions[id] = track
            }
        }
    }

    // MARK: - Chat events

    /// Consume one event for a session. Event snapshots are treated as a
    /// baseline so historical messages and turn ends do not raise notices.
    mutating func received(sessionID: String, title: String, event: DSHChatEvent) {
        let id = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }

        var track = sessions[id] ?? SessionTrack(title: "未命名会话")
        let eventTitle = Self.trimmed(event.title)
        let argumentTitle = Self.trimmed(title)
        if !eventTitle.isEmpty {
            track.title = eventTitle
        } else if !argumentTitle.isEmpty {
            track.title = argumentTitle
        }
        if track.title.isEmpty { track.title = "未命名会话" }
        let displayTitle = track.title
        updateTitles(sessionID: id, title: displayTitle)

        switch event.type {
        case "snapshot":
            if let pending = event.pendingInput {
                track.hints = Self.hintKinds(from: pending)
            }
            for nested in event.events ?? [] {
                switch nested.type {
                case "interaction":
                    applyInteraction(nested, sessionID: id, track: &track)
                case "interaction-resolved":
                    applyResolved(nested, track: &track)
                case "session-state":
                    if let pending = nested.pendingInput {
                        track.hints = Self.hintKinds(from: pending)
                    }
                default:
                    break
                }
                track.markSeen(Self.eventKey(nested))
            }
            if event.live != nil, !track.runActive {
                track.runActive = true
                track.runCycle += 1
                track.endedRecorded = false
            }
            reconcilePending(&track, sessionID: id, title: displayTitle)

        case "interaction":
            let key = Self.eventKey(event)
            if let key, track.seenSet.contains(key) {
                sessions[id] = track
                return
            }
            track.markSeen(key)
            applyInteraction(event, sessionID: id, track: &track)
            reconcilePending(&track, sessionID: id, title: displayTitle)

        case "interaction-resolved":
            let key = Self.eventKey(event)
            if let key, track.seenSet.contains(key) {
                sessions[id] = track
                return
            }
            track.markSeen(key)
            applyResolved(event, track: &track)
            reconcilePending(&track, sessionID: id, title: displayTitle)

        case "assistant/message":
            let key = Self.eventKey(event)
            if let key, track.seenSet.contains(key) {
                sessions[id] = track
                return
            }
            track.markSeen(key)
            if !track.runActive { track.endedRecorded = false }
            let suffix = key ?? "u\(nextSequence + 1)"
            insertNotice(id: "\(id)|reply|\(suffix)", sessionID: id, title: displayTitle,
                         kind: .reply, detail: Self.replySummary(event), isRead: false)

        case "turn/start":
            let key = Self.eventKey(event)
            if let key, track.seenSet.contains(key) {
                sessions[id] = track
                return
            }
            track.markSeen(key)
            if !track.runActive {
                track.runActive = true
                track.runCycle += 1
                track.endedRecorded = false
                insertNotice(id: Self.runNoticeID(sessionID: id, phase: "start", key: key, cycle: track.runCycle),
                             sessionID: id, title: displayTitle, kind: .started, detail: nil, isRead: false)
            }

        case "turn/end":
            let key = Self.eventKey(event)
            if let key, track.seenSet.contains(key) {
                sessions[id] = track
                return
            }
            track.markSeen(key)
            finishRun(&track, sessionID: id, title: displayTitle, key: key, detail: Self.endSummary(event))

        case "session-state":
            if let pending = event.pendingInput {
                track.hints = Self.hintKinds(from: pending)
                reconcilePending(&track, sessionID: id, title: displayTitle)
            }
            if let running = event.running {
                if running {
                    if !track.runActive {
                        track.runActive = true
                        track.runCycle += 1
                        track.endedRecorded = false
                        insertNotice(id: Self.runNoticeID(sessionID: id, phase: "start", key: nil, cycle: track.runCycle),
                                     sessionID: id, title: displayTitle, kind: .started, detail: nil, isRead: false)
                    }
                } else if track.runActive {
                    track.runActive = false
                    if !track.endedRecorded {
                        track.endedRecorded = true
                        insertNotice(id: Self.runNoticeID(sessionID: id, phase: "end", key: nil, cycle: track.runCycle),
                                     sessionID: id, title: displayTitle, kind: .ended, detail: nil, isRead: false)
                    }
                }
            }

        default:
            break
        }

        sessions[id] = track
    }

    // MARK: - Pending approvals and questions

    private func applyInteraction(_ event: DSHChatEvent, sessionID: String, track: inout SessionTrack) {
        guard let interaction = event.interactionValue() else { return }
        guard interaction.sessionId == nil || interaction.sessionId == sessionID else { return }
        guard !track.resolvedSet.contains(interaction.id) else { return }
        guard track.interactions[interaction.id] == nil else { return }
        let kind: WatchNotice.Kind = interaction.isApproval ? .approval : .question
        track.interactions[interaction.id] = PendingInteraction(kind: kind, detail: Self.interactionDetail(interaction))
    }

    private func applyResolved(_ event: DSHChatEvent, track: inout SessionTrack) {
        guard let resolvedID = event.id, !resolvedID.isEmpty else { return }
        if let removed = track.interactions.removeValue(forKey: resolvedID) {
            let sameKindActive = track.interactions.values.contains { $0.kind == removed.kind }
            if !sameKindActive { track.hints.remove(removed.kind) }
        }
        track.markResolved(resolvedID)
    }

    /// Keep one notice per active interaction and at most one status hint per
    /// kind per session. A status hint yields to the matching interaction.
    private mutating func reconcilePending(_ track: inout SessionTrack, sessionID: String, title: String) {
        let interactionPrefix = "\(sessionID)|ix|"
        notices.removeAll { notice in
            guard notice.sessionID == sessionID, notice.id.hasPrefix(interactionPrefix) else { return false }
            let interactionID = String(notice.id.dropFirst(interactionPrefix.count))
            return track.interactions[interactionID] == nil
        }

        let ordered = track.interactions.sorted { $0.key < $1.key }
        for (interactionID, pending) in ordered {
            let noticeID = interactionPrefix + interactionID
            guard !notices.contains(where: { $0.id == noticeID }) else { continue }
            let hintID = Self.hintNoticeID(sessionID: sessionID, kind: pending.kind)
            let hint = notices.first(where: { $0.id == hintID })
            notices.removeAll { $0.id == hintID }
            insertNotice(id: noticeID, sessionID: sessionID, title: title,
                         kind: pending.kind, detail: pending.detail, isRead: hint?.isRead ?? false)
        }

        var covered: Set<WatchNotice.Kind> = []
        for pending in track.interactions.values { covered.insert(pending.kind) }
        let desiredHints = track.hints.subtracting(covered)
        let allKinds: [WatchNotice.Kind] = [.approval, .question]
        for kind in allKinds {
            let hintID = Self.hintNoticeID(sessionID: sessionID, kind: kind)
            if !desiredHints.contains(kind) {
                notices.removeAll { $0.id == hintID }
            } else if !notices.contains(where: { $0.id == hintID }) {
                insertNotice(id: hintID, sessionID: sessionID, title: title,
                             kind: kind, detail: Self.hintDetail(kind), isRead: false)
            }
        }
    }

    // MARK: - Notice storage

    private mutating func insertNotice(id: String, sessionID: String, title: String,
                                       kind: WatchNotice.Kind, detail: String?, isRead: Bool) {
        guard !notices.contains(where: { $0.id == id }) else { return }
        nextSequence += 1
        let notice = WatchNotice(id: id, sessionID: sessionID, title: title, kind: kind,
                                 detail: detail, isRead: isRead, sequence: nextSequence)
        notices.insert(notice, at: 0)
        trimNotices()
    }

    /// Bound ordinary history; unresolved approvals and questions are kept.
    private mutating func trimNotices() {
        while notices.reduce(0, { $0 + ($1.kind.isPending ? 0 : 1) }) > Self.maxHistory {
            guard let index = notices.lastIndex(where: { !$0.kind.isPending }) else { break }
            notices.remove(at: index)
        }
    }

    private mutating func updateTitles(sessionID: String, title: String) {
        for index in notices.indices where notices[index].sessionID == sessionID && notices[index].title != title {
            notices[index].title = title
        }
    }

    private mutating func finishRun(_ track: inout SessionTrack, sessionID: String, title: String, key: String?, detail: String?) {
        track.runActive = false
        guard !track.endedRecorded else { return }
        track.endedRecorded = true
        insertNotice(id: Self.runNoticeID(sessionID: sessionID, phase: "end", key: key, cycle: track.runCycle),
                     sessionID: sessionID, title: title, kind: .ended, detail: detail, isRead: false)
    }

    // MARK: - Formatting helpers

    private static func hintedKind(_ raw: String) -> WatchNotice.Kind? {
        switch raw {
        case "approval": return .approval
        case "question": return .question
        default: return nil
        }
    }

    private static func hintKinds(from pending: [String]?) -> Set<WatchNotice.Kind> {
        var kinds: Set<WatchNotice.Kind> = []
        for raw in pending ?? [] {
            if let kind = hintedKind(raw) { kinds.insert(kind) }
        }
        return kinds
    }

    private static func eventKey(_ event: DSHChatEvent) -> String? {
        if let seq = event.sessionSeq { return "\(event.type)#s\(seq)" }
        if let value = event.id, !value.isEmpty { return "\(event.type)#i\(value)" }
        if let value = event.messageId, !value.isEmpty { return "\(event.type)#m\(value)" }
        if let time = event.time, time > 0 { return "\(event.type)#t\(time)" }
        if let seq = event.seq { return "\(event.type)#q\(seq)" }
        return nil
    }

    private static func runNoticeID(sessionID: String, phase: String, key: String?, cycle: Int) -> String {
        let suffix = key ?? "c\(cycle)"
        return "\(sessionID)|run|\(phase)|\(suffix)"
    }

    private static func hintNoticeID(sessionID: String, kind: WatchNotice.Kind) -> String {
        "\(sessionID)|hint|\(kind == .approval ? "approval" : "question")"
    }

    private static func trimmed(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func preview(_ raw: String) -> String? {
        let collapsed = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        guard collapsed.count > previewLimit else { return collapsed }
        return String(collapsed.prefix(previewLimit - 1)) + "…"
    }

    private static func replySummary(_ event: DSHChatEvent) -> String? {
        let text = (event.content ?? [])
            .filter { $0.type == "text" }
            .compactMap { $0.text }
            .joined(separator: " ")
        return preview(text)
    }

    private static func interactionDetail(_ interaction: DSHInteraction) -> String? {
        if interaction.isApproval {
            let tool = trimmed(interaction.toolName)
            let reason = trimmed(interaction.reason)
            if !tool.isEmpty && !reason.isEmpty { return preview("\(tool)：\(reason)") }
            if !tool.isEmpty { return preview(tool) }
            if !reason.isEmpty { return preview(reason) }
            return "当前有需要审批的操作"
        }
        for question in interaction.questions {
            for candidate in [question.question, question.header, question.detail] {
                let value = trimmed(candidate)
                if !value.isEmpty { return preview(value) }
            }
        }
        return "当前有待回答的问题"
    }

    private static func hintDetail(_ kind: WatchNotice.Kind) -> String? {
        switch kind {
        case .approval: return "当前有需要审批的操作"
        case .question: return "当前有待回答的问题"
        default: return nil
        }
    }

    /// The run has ended; no outcome is inferred from the fact that it stopped.
    private static func endSummary(_ event: DSHChatEvent) -> String? {
        guard let kind = event.reason?.turn?.kind else { return nil }
        switch kind {
        case "error":
            let message = trimmed(event.reason?.turn?.message)
            return preview(message.isEmpty ? "运行出错" : message)
        case "aborted":
            return "已停止"
        default:
            return nil
        }
    }

    // MARK: - Per-session tracking

    private struct PendingInteraction {
        let kind: WatchNotice.Kind
        let detail: String?
    }

    private struct SessionTrack {
        var title: String
        var runActive = false
        var runCycle = 0
        var endedRecorded = false
        var hints: Set<WatchNotice.Kind> = []
        var interactions: [String: PendingInteraction] = [:]
        var seen: [String] = []
        var seenSet: Set<String> = []
        var resolved: [String] = []
        var resolvedSet: Set<String> = []

        init(title: String) {
            self.title = title
        }

        mutating func markSeen(_ key: String?) {
            guard let key, !key.isEmpty, seenSet.insert(key).inserted else { return }
            seen.append(key)
            while seen.count > WatchNotices.maxSeenKeys {
                let old = seen.removeFirst()
                seenSet.remove(old)
            }
        }

        mutating func markResolved(_ id: String) {
            guard !id.isEmpty, resolvedSet.insert(id).inserted else { return }
            resolved.append(id)
            while resolved.count > WatchNotices.maxSeenKeys {
                let old = resolved.removeFirst()
                resolvedSet.remove(old)
            }
        }
    }
}
