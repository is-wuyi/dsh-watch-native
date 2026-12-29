import Foundation

/// Remote hints have no approval id. Only interactions delivered to this
/// watch may be submitted. Never open background chats just to count them.
enum WatchAttention: Equatable {
    case approval, question

    init?(_ pending: [String]?) {
        if pending?.contains("approval") == true { self = .approval }
        else if pending?.contains("question") == true { self = .question }
        else { return nil }
    }

    var label: String { self == .approval ? "待审批" : "待回答" }
}

struct WatchSessionEntry: Identifiable {
    let session: DSHSession
    let workspace: String
    let running: Bool
    let attention: WatchAttention?
    var id: String { session.id }
}

struct WatchSessionGroup: Identifiable {
    let id: String
    let title: String
    let items: [WatchSessionEntry]
    var isPriority: Bool { id == "pending" || id == "running" }
}

enum WatchScope: Hashable {
    case all, pinned, running, ungrouped, workspace(String)

    func title(in home: DSHHome?) -> String {
        switch self {
        case .all: return "DSH"
        case .pinned: return "已置顶"
        case .running: return "活动中"
        case .ungrouped: return "未分组"
        case .workspace(let id):
            let name = home?.workspaces.first { $0.id == id }?.title ?? ""
            return name.isEmpty ? "工作区" : name
        }
    }

    func includes(_ item: WatchSessionEntry, sectionID: String) -> Bool {
        switch self {
        case .all: return true
        case .pinned: return item.session.pinned == true
        case .running: return item.running || item.attention != nil
        case .ungrouped: return sectionID == "other"
        case .workspace(let id): return sectionID == "folder/" + id
        }
    }
}

struct WatchDesk {
    let groups: [WatchSessionGroup]
    let byID: [String: WatchSessionEntry]

    /// Keep the number of status reads bounded on cellular connections.
    static func candidates(_ home: DSHHome) -> [String] {
        let sessions = home.workspaces.flatMap(\.sessions) + (home.ungrouped ?? [])
        var seen = Set<String>()
        return sessions.filter { $0.running && seen.insert($0.id).inserted }
            .sorted { $0.updatedAt > $1.updatedAt }.prefix(6).map(\.id)
    }

    init(home: DSHHome?, states: [String: DSHSessionStatus], query: String, scope: WatchScope = .all) {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var rows: [WatchSessionGroup] = []
        var known: [String: WatchSessionEntry] = [:]
        var pending: [WatchSessionEntry] = []
        var running: [WatchSessionEntry] = []

        func add(id: String, title: String, sessions: [DSHSession]) {
            var idle: [WatchSessionEntry] = []
            for session in sessions where known[session.id] == nil {
                let status = states[session.id]
                let entry = WatchSessionEntry(session: session, workspace: title,
                    running: status?.running ?? session.running, attention: WatchAttention(status?.pendingInput))
                guard scope.includes(entry, sectionID: id) else { continue }
                known[entry.id] = entry
                guard term.isEmpty || title.localizedCaseInsensitiveContains(term)
                    || session.effectiveTitle.localizedCaseInsensitiveContains(term) else { continue }
                if entry.attention != nil { pending.append(entry) }
                else if entry.running { running.append(entry) }
                else { idle.append(entry) }
            }
            guard !idle.isEmpty else { return }
            idle.sort { a, b in
                let lhs = a.session.pinned == true, rhs = b.session.pinned == true
                return lhs == rhs ? a.session.updatedAt > b.session.updatedAt : lhs
            }
            rows.append(WatchSessionGroup(id: id, title: title, items: idle))
        }
        for w in home?.workspaces ?? [] {
            add(id: "folder/" + w.id, title: w.title.isEmpty ? "未命名工作区" : w.title, sessions: w.sessions)
        }
        add(id: "other", title: "未分组", sessions: home?.ungrouped ?? [])
        for (id, name, items) in [("running", "进行中", running), ("pending", "等你处理", pending)] where !items.isEmpty {
            let sorted = items.sorted { $0.session.updatedAt > $1.session.updatedAt }
            rows.insert(WatchSessionGroup(id: id, title: name, items: sorted), at: 0)
        }
        groups = rows
        byID = known
    }

    struct Match: Identifiable {
        let entry: WatchSessionEntry
        let snippet: String
        var id: String { entry.id }
    }

    /// Respect the same workspace/archive visibility as the home list.
    func matches(_ hits: [DSHSearchItem]) -> [Match] {
        var seen = Set<String>()
        return hits.compactMap { hit in
            guard let id = hit.sessionId ?? hit.id, let entry = byID[id], seen.insert(id).inserted else { return nil }
            return Match(entry: entry, snippet: hit.snippet ?? "")
        }
    }
}

/// Search user-visible text only. Exclude reasoning, tools and hidden attachments.
struct WatchMessageMatch: Identifiable {
    let id: String
    let event: DSHChatEvent
    let snippet: String
    var isUser: Bool { event.type == "user/message" }

    static func body(_ event: DSHChatEvent) -> String {
        (event.content ?? []).filter { $0.type == "text" }.compactMap(\.text).joined(separator: "\n")
    }

    static func search(_ events: [DSHChatEvent], query: String) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var result: [Self] = []
        for (index, event) in events.enumerated().reversed() {
            guard event.type == "user/message" || event.type == "assistant/message" else { continue }
            let text = body(event)
            guard !text.isEmpty else { continue }
            let start: String.Index
            if term.isEmpty { start = text.startIndex }
            else if let range = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) {
                start = text.index(range.lowerBound, offsetBy: -10, limitedBy: text.startIndex) ?? text.startIndex
            } else { continue }
            let line = (start == text.startIndex ? "" : "…") + String(text[start...].prefix(72))
            result.append(Self(id: event.sessionSeq.map { "seq/\($0)" } ?? "row/\(index)", event: event,
                               snippet: line.replacingOccurrences(of: "\n", with: " ")))
        }
        return result
    }
}

/// An open delivery sheet belongs to a specific run, never the next one.
struct WatchDelivery: Identifiable {
    let id: Int
    func applies(to revision: Int, running: Bool) -> Bool { running && id == revision }
}
