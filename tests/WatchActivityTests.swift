import Foundation

@main
struct WatchActivityTests {
    static func event(_ type: String, seq: Int = 0, callId: String? = nil, name: String? = nil,
                      text: String? = nil, toolName: String? = nil, isError: Bool? = nil,
                      errorMessage: String? = nil, reason: String? = nil) -> DSHChatEvent {
        var object: [String: Any] = ["type": type]
        if seq > 0 { object["sessionSeq"] = seq }
        if let callId { object["callId"] = callId }
        if let name { object["name"] = name }
        if let toolName { object["toolName"] = toolName }
        if let text { object["content"] = [["type": "text", "text": text]] }
        if let isError { object["isError"] = isError }
        if let errorMessage { object["errorMessage"] = errorMessage }
        if let reason { object["reason"] = ["kind": reason, "message": "失败原因"] }
        let data = try! JSONSerialization.data(withJSONObject: object)
        return try! JSONDecoder().decode(DSHChatEvent.self, from: data)
    }

    static func main() {
        basicGrouping()
        concurrentPairing()
        standaloneResults()
        duplicates()
        missingCallIdentifiers()
        namesAndErrors()
        stabilityAndUniqueness()
        precondition(WatchActivityGroup.make([]).isEmpty)
        print("Watch activity folding: all checks passed")
    }

    static func basicGrouping() {
        let rows = TranscriptRow.make([
            event("user/message", seq: 1, text: "帮我看看"),
            event("assistant/message", seq: 2, text: "先读取文件"),
            event("tool/call", seq: 3, callId: "c1", name: "read"),
            event("tool/result", seq: 4, callId: "c1", text: "ok"),
            event("tool/call", seq: 5, callId: "c2", name: "bash"),
            event("tool/result", seq: 6, callId: "c2", text: "done"),
            event("assistant/message", seq: 7, text: "完成"),
            event("turn/end", seq: 8, reason: "error")
        ])
        let groups = WatchActivityGroup.make(rows)
        precondition(groups.count == 5)
        precondition(groups.map(\.kind) == [.row, .row, .tools, .row, .row])
        precondition(groups.flatMap(\.rows).map(\.id) == rows.map(\.id))
        precondition(groups[0].id == rows[0].id && groups[0].rows.map(\.id) == [rows[0].id])
        precondition(groups[1].id == rows[1].id && groups[3].id == rows[6].id && groups[4].id == rows[7].id)

        let tool = groups[2]
        precondition(tool.isToolGroup)
        precondition(tool.rows.map(\.id) == Array(rows[2...5]).map(\.id))
        precondition(tool.rows.map(\.event.type) == ["tool/call", "tool/result", "tool/call", "tool/result"])
        precondition(tool.operationCount == 2)
        precondition(tool.toolNames == ["read", "bash"] && tool.nameSummary == "read、bash")
        precondition(tool.title == "2 个操作")
        precondition(!tool.hasError && tool.errorCount == 0 && tool.errorSummary == nil
                     && tool.errorPreview == nil && tool.errorMessages.isEmpty)

        let single = WatchActivityGroup.make(TranscriptRow.make([
            event("tool/call", seq: 1, callId: "solo", name: "read")
        ]))
        precondition(single.count == 1 && single[0].kind == .tools)
        precondition(single[0].operationCount == 1 && single[0].toolNames == ["read"])
        precondition(single[0].title == "1 个操作" && single[0].rows.count == 1)
    }

    static func concurrentPairing() {
        let rows = TranscriptRow.make([
            event("tool/call", seq: 1, callId: "a", name: "read"),
            event("tool/call", seq: 2, callId: "b", name: "bash"),
            event("tool/call", seq: 3, callId: "c", name: "grep"),
            event("tool/result", seq: 4, callId: "b", text: "failed", isError: true, errorMessage: "exit 1"),
            event("tool/result", seq: 5, callId: "a", text: "contents"),
            event("tool/result", seq: 6, callId: "c", text: "match", isError: true)
        ])
        let groups = WatchActivityGroup.make(rows)
        precondition(groups.count == 1)
        let group = groups[0]
        precondition(group.rows.map(\.id) == rows.map(\.id))
        precondition(group.rows.map(\.event.type) == [
            "tool/call", "tool/call", "tool/call", "tool/result", "tool/result", "tool/result"
        ])
        precondition(group.operationCount == 3)
        precondition(group.toolNames == ["read", "bash", "grep"] && group.nameSummary == "read、bash、grep")
        precondition(group.hasError && group.errorCount == 2)
        precondition(group.errorSummary == "2 个错误")
        precondition(group.errorMessages == ["exit 1"] && group.errorPreview == "exit 1")

        let reversed = WatchActivityGroup.make(TranscriptRow.make([
            event("tool/result", seq: 1, callId: "x", text: "out"),
            event("tool/call", seq: 2, callId: "x", name: "read")
        ]))
        precondition(reversed.count == 1 && reversed[0].operationCount == 1)
        precondition(reversed[0].toolNames == ["read"] && reversed[0].rows.count == 2)
    }

    static func standaloneResults() {
        let rows = TranscriptRow.make([
            event("tool/call", seq: 1, callId: "a", name: "read"),
            event("tool/result", seq: 2, callId: "a", text: "ok"),
            event("tool/result", seq: 3, callId: "orphan", text: "old output", isError: true, errorMessage: "旧错误"),
            event("tool/result", seq: 4, text: "no id result")
        ])
        let group = WatchActivityGroup.make(rows)[0]
        precondition(group.operationCount == 3)
        precondition(group.rows.count == 4 && group.rows.map(\.id) == rows.map(\.id))
        precondition(group.toolNames == ["read", "工具结果"] && group.nameSummary == "read、工具结果")
        precondition(group.errorCount == 1 && group.errorSummary == "1 个错误")
        precondition(group.errorMessages == ["旧错误"] && group.errorPreview == "旧错误")

        let lone = WatchActivityGroup.make(TranscriptRow.make([
            event("tool/result", seq: 1, callId: "missing", text: "x")
        ]))
        precondition(lone.count == 1 && lone[0].kind == .tools)
        precondition(lone[0].operationCount == 1 && lone[0].toolNames == ["工具结果"])
        precondition(!lone[0].hasError && lone[0].rows.count == 1)
    }

    static func duplicates() {
        let rows = TranscriptRow.make([
            event("tool/call", seq: 1, callId: "a", name: "read"),
            event("tool/result", seq: 2, callId: "a", text: "first", isError: true, errorMessage: "boom"),
            event("tool/result", seq: 2, callId: "a", text: "first", isError: true, errorMessage: "boom"),
            event("tool/call", seq: 1, callId: "a", name: "read"),
            event("tool/call", seq: 3, callId: "b", name: "bash"),
            event("tool/result", seq: 4, callId: "b", text: "ok")
        ])
        let groups = WatchActivityGroup.make(rows)
        precondition(groups.count == 1)
        let group = groups[0]
        precondition(group.rows.count == 6 && group.rows.map(\.id) == rows.map(\.id))
        precondition(group.operationCount == 2)
        precondition(group.toolNames == ["read", "bash"])
        precondition(group.errorCount == 1 && group.errorSummary == "1 个错误")
        precondition(group.errorMessages == ["boom"] && group.errorPreview == "boom")
    }

    static func missingCallIdentifiers() {
        let paired = WatchActivityGroup.make(TranscriptRow.make([
            event("tool/call", seq: 1, name: "read"),
            event("tool/result", seq: 2, text: "ok")
        ]))
        precondition(paired.count == 1 && paired[0].operationCount == 1)
        precondition(paired[0].toolNames == ["read"] && paired[0].rows.count == 2)

        let emptyID = WatchActivityGroup.make(TranscriptRow.make([
            event("tool/call", seq: 1, callId: "", name: "read"),
            event("tool/result", seq: 2, callId: "", text: "ok")
        ]))
        precondition(emptyID.count == 1 && emptyID[0].operationCount == 1)
        precondition(emptyID[0].toolNames == ["read"] && emptyID[0].rows.count == 2)

        let fifo = WatchActivityGroup.make(TranscriptRow.make([
            event("tool/call", seq: 1, name: "read"),
            event("tool/call", seq: 2, name: "bash"),
            event("tool/result", seq: 3, text: "r1"),
            event("tool/result", seq: 4, text: "r2")
        ]))
        precondition(fifo.count == 1 && fifo[0].operationCount == 2)
        precondition(fifo[0].toolNames == ["read", "bash"] && fifo[0].rows.count == 4)

        let partial = WatchActivityGroup.make(TranscriptRow.make([
            event("tool/call", seq: 1, name: "read"),
            event("tool/call", seq: 2, name: "bash"),
            event("tool/result", seq: 3, text: "r1")
        ]))
        precondition(partial[0].operationCount == 2 && partial[0].toolNames == ["read", "bash"])
        precondition(partial[0].rows.count == 3)

        let mixed = WatchActivityGroup.make(TranscriptRow.make([
            event("tool/call", seq: 1, name: "read"),
            event("tool/result", seq: 2, callId: "other", text: "out"),
            event("tool/result", seq: 3, text: "read out")
        ]))
        precondition(mixed[0].operationCount == 2 && mixed[0].toolNames == ["read", "工具结果"])
        precondition(mixed[0].rows.count == 3)
    }

    static func namesAndErrors() {
        let rows = TranscriptRow.make([
            event("tool/call", seq: 1, callId: "a", name: "read"),
            event("tool/result", seq: 2, callId: "a", text: "ok"),
            event("tool/call", seq: 3, callId: "b", name: "read"),
            event("tool/result", seq: 4, callId: "b", text: "ok"),
            event("tool/call", seq: 5, callId: "c", name: "  "),
            event("tool/result", seq: 6, callId: "c", text: "ok"),
            event("tool/result", seq: 7, callId: "d", text: "ok", toolName: "web")
        ])
        let group = WatchActivityGroup.make(rows)[0]
        precondition(group.operationCount == 4)
        precondition(group.toolNames == ["read", "工具调用", "web"])
        precondition(group.nameSummary == "read、工具调用、web")

        let callError = WatchActivityGroup.make(TranscriptRow.make([
            event("tool/call", seq: 1, callId: "a", name: "read", isError: true, errorMessage: "调用失败"),
            event("tool/result", seq: 2, callId: "a", text: "ok")
        ]))[0]
        precondition(callError.errorCount == 1 && callError.errorMessages == ["调用失败"])
        precondition(callError.errorPreview == "调用失败")

        let messageOnly = WatchActivityGroup.make(TranscriptRow.make([
            event("tool/result", seq: 1, callId: "a", text: "x", errorMessage: "  msg  ")
        ]))[0]
        precondition(messageOnly.hasError && messageOnly.errorCount == 1 && messageOnly.errorSummary == "1 个错误")
        precondition(messageOnly.errorPreview == "msg" && messageOnly.errorMessages == ["msg"])
    }

    static func stabilityAndUniqueness() {
        let baseRows = TranscriptRow.make([
            event("user/message", seq: 1, text: "hi"),
            event("tool/call", seq: 2, callId: "a", name: "read"),
            event("tool/result", seq: 3, callId: "a", text: "ok")
        ])
        let first = WatchActivityGroup.make(baseRows)
        let grownRows = TranscriptRow.make([
            event("user/message", seq: 1, text: "hi"),
            event("tool/call", seq: 2, callId: "a", name: "read"),
            event("tool/result", seq: 3, callId: "a", text: "ok"),
            event("tool/call", seq: 4, callId: "b", name: "bash")
        ])
        let grown = WatchActivityGroup.make(grownRows)
        precondition(first.count == 2 && grown.count == 2)
        precondition(first.map(\.id) == grown.map(\.id))
        precondition(grown[1].operationCount == 2 && grown[1].rows.count == 3)

        let splitRows = TranscriptRow.make([
            event("user/message", seq: 1, text: "a"),
            event("assistant/message", seq: 2, text: "b"),
            event("tool/call", seq: 3, callId: "a", name: "read"),
            event("tool/result", seq: 4, callId: "a", text: "ok"),
            event("assistant/message", seq: 5, text: "c"),
            event("tool/call", seq: 6, callId: "b", name: "bash"),
            event("tool/result", seq: 7, callId: "b", text: "ok")
        ])
        let split = WatchActivityGroup.make(splitRows)
        precondition(split.map(\.kind) == [.row, .row, .tools, .row, .tools])
        precondition(split.flatMap(\.rows).map(\.id) == splitRows.map(\.id))
        precondition(Set(split.map(\.id)).count == split.count)
        precondition(split[2].operationCount == 1 && split[4].operationCount == 1)

        let colliding = WatchActivityGroup.make([
            TranscriptRow(id: "tools:x", event: event("assistant/message", seq: 1, text: "a")),
            TranscriptRow(id: "x", event: event("tool/call", seq: 2, callId: "a", name: "read"))
        ])
        precondition(colliding.count == 2)
        precondition(colliding[0].id == "tools:x" && colliding[0].kind == .row)
        precondition(colliding[1].kind == .tools && colliding[1].id != colliding[0].id)
        precondition(Set(colliding.map(\.id)).count == 2)
    }
}
