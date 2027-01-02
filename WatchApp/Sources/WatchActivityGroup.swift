import Foundation

/// One display unit in the watch transcript: either a single ordinary row or a
/// contiguous run of tool calls/results folded into one compact activity group.
struct WatchActivityGroup: Identifiable {
    enum Kind: Equatable {
        case row
        case tools
    }

    let id: String
    let rows: [TranscriptRow]
    let kind: Kind
    private let stats: WatchToolStats

    init(id: String, rows: [TranscriptRow], kind: Kind) {
        self.id = id
        self.rows = rows
        self.kind = kind
        self.stats = kind == .tools ? WatchToolStats(rows: rows) : .empty
    }

    /// Folds contiguous runs of tool rows without dropping, deduplicating or
    /// reordering the original rows. Ordinary rows stay single-row groups.
    static func make(_ rows: [TranscriptRow]) -> [WatchActivityGroup] {
        var groups: [WatchActivityGroup] = []
        var usedIDs = Set<String>()
        var toolRows: [TranscriptRow] = []

        func uniqueID(_ base: String) -> String {
            var candidate = base
            var suffix = 1
            while usedIDs.contains(candidate) {
                suffix += 1
                candidate = base + "#\(suffix)"
            }
            usedIDs.insert(candidate)
            return candidate
        }

        func flushTools() {
            guard let first = toolRows.first else { return }
            let group = WatchActivityGroup(id: uniqueID("tools:" + first.id), rows: toolRows, kind: .tools)
            groups.append(group)
            toolRows.removeAll(keepingCapacity: true)
        }

        for row in rows {
            if WatchToolStats.isToolRow(row) {
                toolRows.append(row)
            } else {
                flushTools()
                groups.append(WatchActivityGroup(id: uniqueID(row.id), rows: [row], kind: .row))
            }
        }
        flushTools()
        return groups
    }

    var isToolGroup: Bool { kind == .tools }
    var operationCount: Int { stats.operationCount }
    var toolNames: [String] { stats.toolNames }
    var nameSummary: String { toolNames.joined(separator: "、") }
    var title: String { "\(operationCount) 个操作" }
    var errorCount: Int { stats.errorCount }
    var hasError: Bool { errorCount > 0 }
    var errorSummary: String? { errorCount > 0 ? "\(errorCount) 个错误" : nil }
    var errorMessages: [String] { stats.errorMessages }
    var errorPreview: String? { errorMessages.first }
}

private struct WatchToolOperation {
    let key: String
    var hasCall = false
    var hasResult = false
    var callName: String?
    var resultName: String?
    var isError = false
    var errorMessages: [String] = []

    init(key: String) {
        self.key = key
    }
}

/// Pairing rules:
/// - Non-empty call ids pair calls with results regardless of row order.
/// - Repeated call ids and repeated result rows are kept as original rows but
///   count as one operation and at most one error.
/// - Calls without a call id pair with results without a call id in arrival
///   order; an unmatched result is its own operation.
/// - Error messages are unique, trimmed and kept in row order.
private struct WatchToolStats {
    let operationCount: Int
    let toolNames: [String]
    let errorCount: Int
    let errorMessages: [String]

    static let empty = WatchToolStats(operationCount: 0, toolNames: [], errorCount: 0, errorMessages: [])

    private init(operationCount: Int, toolNames: [String], errorCount: Int, errorMessages: [String]) {
        self.operationCount = operationCount
        self.toolNames = toolNames
        self.errorCount = errorCount
        self.errorMessages = errorMessages
    }

    static func isToolRow(_ row: TranscriptRow) -> Bool {
        row.event.type == "tool/call" || row.event.type == "tool/result"
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    init(rows: [TranscriptRow]) {
        var order: [String] = []
        var operations: [String: WatchToolOperation] = [:]
        var pendingCallsWithoutID: [String] = []
        var synthetic = 0

        func syntheticKey(_ prefix: String, _ row: TranscriptRow) -> String {
            synthetic += 1
            return "\(prefix):\(synthetic):\(row.id)"
        }

        for row in rows {
            let event = row.event
            let isCall = event.type == "tool/call"
            let isResult = event.type == "tool/result"
            guard isCall || isResult else { continue }
            let callID = WatchToolStats.nonEmpty(event.callId)

            let key: String
            if let callID {
                key = "call:" + callID
            } else if isCall {
                key = syntheticKey("call", row)
            } else if let pending = pendingCallsWithoutID.first {
                key = pending
            } else {
                key = syntheticKey("result", row)
            }

            var operation = operations[key] ?? WatchToolOperation(key: key)
            if operations[key] == nil {
                order.append(key)
                if isCall && callID == nil {
                    pendingCallsWithoutID.append(key)
                }
            }

            if isCall {
                operation.hasCall = true
                if operation.callName == nil {
                    operation.callName = WatchToolStats.nonEmpty(event.name)
                }
            } else if isResult {
                operation.hasResult = true
                if operation.resultName == nil {
                    operation.resultName = WatchToolStats.nonEmpty(event.name) ?? WatchToolStats.nonEmpty(event.toolName)
                }
                if let index = pendingCallsWithoutID.firstIndex(of: key) {
                    pendingCallsWithoutID.remove(at: index)
                }
            }

            if event.isError == true {
                operation.isError = true
            }
            if let message = WatchToolStats.nonEmpty(event.errorMessage) {
                operation.isError = true
                if !operation.errorMessages.contains(message) {
                    operation.errorMessages.append(message)
                }
            }
            operations[key] = operation
        }

        var names: [String] = []
        var errors = 0
        var messages: [String] = []
        for key in order {
            guard let operation = operations[key] else { continue }
            let label: String
            if let name = operation.callName ?? operation.resultName {
                label = name
            } else if operation.hasCall {
                label = "工具调用"
            } else {
                label = "工具结果"
            }
            if !names.contains(label) {
                names.append(label)
            }
            if operation.isError {
                errors += 1
                for message in operation.errorMessages where !messages.contains(message) {
                    messages.append(message)
                }
            }
        }
        self.init(operationCount: order.count, toolNames: names, errorCount: errors, errorMessages: messages)
    }
}
