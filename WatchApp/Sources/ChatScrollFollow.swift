import Foundation

/// All distances are in points. The end clearance is *inside* the scrolling
/// content, so reaching this edge means the last line clears the controls.
struct ChatViewport: Equatable {
    let offset: CGFloat
    let content: CGFloat
    let height: CGFloat

    var distance: CGFloat { max(0, content - height - offset) }
}

/// A jump is a request, not proof of arrival. Only the scroll surface can
/// confirm that we reached the end. Avoid tracking per-token scroll ticks
/// as user movement; new text increases content height without dragging.
struct ChatFollowState: Equatable {
    private(set) var follows = true
    private(set) var interacting = false
    private var deferred = false

    mutating func observe(from old: ChatViewport, to new: ChatViewport) {
        guard new.height > 0, new.content > 0 else { return }
        if new.distance <= 4 {
            follows = true
        } else if new.distance > 12 && (interacting ||
            (new.offset < old.offset - 0.1 && abs(old.content - new.content) < 1 && old.height == new.height)) {
            // The crown can adjust the offset without reporting a drag.
            follows = false
            deferred = false
        }
    }

    mutating func setInteracting(_ active: Bool) -> Bool {
        interacting = active
        guard !active else { return false }
        defer { deferred = false }
        return follows && deferred
    }

    mutating func shouldScrollForUpdate() -> Bool {
        guard follows else { return false }
        if interacting { deferred = true; return false }
        return true
    }
}
