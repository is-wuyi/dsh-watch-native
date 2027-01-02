import Foundation

/// Options persist locally. Reading checkpoints never leave the live view.
enum WatchSendPreference: String, CaseIterable, Identifiable {
    case choose, queue, steer
    static let key = "watch.delivery.preference"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .choose: return "每次询问"
        case .queue: return "默认排队"
        case .steer: return "默认引导"
        }
    }

    /// A nil result opens the picker. Idle sends never interrupt a job.
    func delivery(running: Bool, longPress: Bool) -> DSHPromptMode? {
        guard running else { return .queue }
        if longPress || self == .choose { return nil }
        return self == .steer ? .steer : .queue
    }
}

/// Keep one in-memory checkpoint for a short wrist-down interval. The stack
/// starts empty on every cold launch. No identifiers or chat data go to disk.
final class ReadingCheckpoint {
    private var lastOffset: CGFloat?
    private var suspended: (at: TimeInterval, position: CGFloat?)?
    private static let warmWindow: TimeInterval = 5 * 60

    func track(_ point: CGFloat, following: Bool) {
        guard suspended == nil else { return }
        lastOffset = following ? nil : max(0, point)
    }

    func suspend(now: TimeInterval) {
        if suspended == nil { suspended = (now, lastOffset) }
    }

    func resume(now: TimeInterval) -> CGFloat? {
        defer { suspended = nil }
        guard let suspended, now >= suspended.at, now - suspended.at <= Self.warmWindow else { return nil }
        return suspended.position
    }
}

enum DraftEdit {
    /// Preserve an in-progress draft. Never treat an old message as permission
    /// to resend it, reattach images, or silently rewrite conversation history.
    static func append(_ text: String, to draft: String, quote: Bool) -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return draft }
        let value = quote ? text.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n") + "\n" : text
        return draft + (draft.isEmpty || draft.hasSuffix("\n") ? "" : "\n") + value
    }
}
