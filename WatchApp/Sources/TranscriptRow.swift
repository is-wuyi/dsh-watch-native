import Foundation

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
