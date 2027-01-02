import Foundation

/// Versioned work panel. Published actions are an allow-list, not a promise
/// that a read-only or disconnected session can be mutated.
struct WatchWorkData: Decodable {
    struct Tree: Decodable, Identifiable { let id: String; let title: String }
    struct Item: Decodable, Identifiable {
        let id: String
        let parent: String?
        let title: String
        let status: String
        let done: [Double]?
        let note: String?
        let priority: String?

        var stateLabel: String {
            switch status {
            case "done": return "完成"
            case "active": return "进行中"
            case "paused": return "已暂停"
            case "blocked": return "受阻"
            case "pending": return "待开始"
            case "retired": return "已移除"
            default: return "未知"
            }
        }

        var progress: Double? {
            guard let done, done.count == 2, done[1] > 0 else { return nil }
            return min(1, max(0, done[0] / done[1]))
        }
    }
    struct Report: Decodable, Identifiable { let id: String; let summary: String; let at: Double }
    struct Goal: Decodable, Identifiable {
        let id: String
        let revision: Int
        let objective: String
        let phase: String
        let roundsStarted: Int
        let maxGoalRounds: Int
        let activation: String?
        let reason: String?
        var stateLabel: String {
            switch phase {
            case "complete": return "已完成"
            case "paused": return "已暂停"
            case "blocked": return "受阻"
            case "active":
                switch activation {
                case "armed": return "自动继续已开"
                case "disarmed": return "等待恢复"
                default: return "活动中"
                }
            default: return "未知"
            }
        }
        var canResume: Bool {
            guard roundsStarted < maxGoalRounds else { return false }
            return phase == "paused" || phase == "blocked" || (phase == "active" && activation == "disarmed")
        }
    }
    struct QueueItem: Decodable, Identifiable {
        let id: String
        let placement: String
        let text: String
        let editable: Bool
    }

    let sessionId: String
    let capabilities: [String]
    let trees: [Tree]
    let treeId: String?
    let tasks: [Item]
    let reports: [Report]
    let goal: Goal?
    let queue: [QueueItem]
    let running: Bool
    let retrySeq: Int?

    var treeTitle: String? { trees.first { $0.id == treeId }?.title }
    var canRetry: Bool { retrySeq != nil && !running && queue.isEmpty && capabilities.contains("retry") }

    /// Bound traversal when a tree is incomplete. Do not double-count groups.
    struct Line: Identifiable {
        let item: Item
        let depth: Int
        let leaf: Bool
        var id: String { item.id }
    }

    func lines(openOnly: Bool) -> [Line] {
        var seen = Set<String>()
        let visible = tasks.filter { $0.status != "retired" && seen.insert($0.id).inserted }
        let children = Dictionary(grouping: visible, by: { $0.parent })
        var lines: [Line] = []
        var visited = Set<String>()
        func visit(_ root: Item) {
            var pending = [(root, 0)]
            while let (item, level) = pending.popLast() {
                guard visited.insert(item.id).inserted else { continue }
                let nested = children[item.id] ?? []
                if !openOnly || item.status != "done" {
                    lines.append(Line(item: item, depth: level, leaf: nested.isEmpty))
                }
                for child in nested.reversed() { pending.append((child, level + 1)) }
            }
        }
        for item in visible where !seen.contains(item.parent ?? "") { visit(item) }
        for item in visible where !visited.contains(item.id) { visit(item) }
        return lines
    }
}

struct WatchWorkResponse: Decodable {
    let ok: Bool
    let work: WatchWorkData?
    let outcome: String?
    let childId: String?
}

/// The legacy native API exposes real queue state even without the work bridge.
struct WatchQueueStatus: Decodable {
    struct Part: Decodable { let type: String?; let text: String? }
    struct Entry: Decodable { let id: String; let placement: String; let content: [Part]? }
    struct State: Decodable { let queue: [Entry]?; let running: Bool }
    let state: State

    func readOnly(session: String) -> WatchWorkData {
        let queue = (state.queue ?? []).prefix(40).map { entry in
            let body = (entry.content ?? []).map { $0.type == "text" ? $0.text ?? "" : "[附件]" }.joined(separator: " ")
            return WatchWorkData.QueueItem(id: entry.id, placement: entry.placement,
                                           text: String(body.prefix(480)), editable: false)
        }
        return WatchWorkData(sessionId: session, capabilities: [], trees: [], treeId: nil, tasks: [],
                             reports: [], goal: nil, queue: queue, running: state.running, retrySeq: nil)
    }
}

enum WatchWorkChange {
    case create(String, Int)
    case pause(WatchWorkData.Goal)
    case resume(WatchWorkData.Goal)
    case control(String, WatchWorkData.Item, pause: Bool)
    case priority(String, WatchWorkData.Item, String?)
    case edit(String, String)
    case remove(String)
    case fork(Int?)
    case retry(Int)

    var op: String {
        switch self {
        case .create: return "goal.create"
        case .pause: return "goal.pause"
        case .resume: return "goal.resume"
        case .control(_, _, let pause): return pause ? "task.pause" : "task.resume"
        case .priority: return "task.priority"
        case .edit: return "queue.edit"
        case .remove: return "queue.remove"
        case .fork: return "session.fork"
        case .retry: return "retry"
        }
    }

    var label: String {
        switch self {
        case .create: return "创建目标"
        case .pause: return "暂停目标"
        case .resume: return "恢复目标"
        case .control(_, _, let pause): return pause ? "请求暂停" : "请求继续"
        case .priority(_, _, let priority): return priority.map { "设为 \($0)" } ?? "清除优先级"
        case .edit: return "保存队列修改"
        case .remove: return "移出队列"
        case .fork(let seq): return seq == nil ? "从最近完成的轮次分叉" : "从此处分叉"
        case .retry: return "重试失败回合"
        }
    }

    var detail: String {
        switch self {
        case .create(let objective, let limit): return "将自动继续，最多 \(limit) 轮并消耗模型额度。\n" + objective
        case .pause(let goal): return "暂停自动续跑，不会中止当前回复。\n" + goal.objective
        case .resume(let goal): return "将恢复自动续跑，可能消耗模型额度。\n" + goal.objective
        case .control(_, let item, _): return "给智能体发送请求，可能打断当前工作。等待智能体确认后才生效。\n" + item.title
        case .priority(_, let item, _): return item.title
        case .edit(_, let text): return text
        case .remove: return "移除一条尚未执行的输入，不可撤销。"
        case .fork: return "新建保留此前历史的分支。原会话不变。"
        case .retry: return "继续最近一次可重试的失败回合，可能消耗模型额度。"
        }
    }

    func body(sessionID: String) -> [String: Any] {
        var value: [String: Any] = ["sessionId": sessionID, "op": op, "confirmed": true]
        switch self {
        case .create(let text, let limit): value["objective"] = text; value["maxGoalRounds"] = limit
        case .pause(let goal), .resume(let goal): value["goalId"] = goal.id; value["revision"] = goal.revision
        case .control(let tree, let item, _): value["treeId"] = tree; value["taskId"] = item.id
        case .priority(let tree, let item, let level):
            value["treeId"] = tree; value["taskId"] = item.id; value["priority"] = (level as Any?) ?? NSNull()
        case .edit(let item, let text): value["itemId"] = item; value["text"] = text
        case .remove(let item): value["itemId"] = item
        case .fork(let seq): if let seq { value["atSeq"] = seq }
        case .retry(let seq): value["failureSeq"] = seq
        }
        return value
    }
}
