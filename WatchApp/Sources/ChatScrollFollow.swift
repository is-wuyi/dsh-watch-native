import Foundation

/// Distances include the transparent space that keeps the final line clear.
struct ChatViewport: Equatable {
    let offset: CGFloat
    let content: CGFloat
    let height: CGFloat

    var endOffset: CGFloat { max(0, content - height) }
    var distance: CGFloat { max(0, content - height - offset) }
}

/// Only a measured arrival resumes following. A tap can start a seek, but
/// it does not remove the button until we are actually at the latest line.
struct ChatFollowState: Equatable {
    private(set) var follows = true
    private(set) var interacting = false
    private var deferred = false
    private var seeking = false
    private var measured = false

    mutating func requestJump() { seeking = true }

    /// A lazy stack can revise its estimated extent after the initial scroll.
    /// Return the measured destination only when layout, not the reader, moved it.
    @discardableResult
    mutating func observe(from old: ChatViewport, to new: ChatViewport) -> CGFloat? {
        guard new.height > 0, new.content > 0 else { return nil }
        let resized = !measured || abs(old.content - new.content) >= 0.5 || old.height != new.height
        measured = true
        if new.distance <= 4 {
            follows = true
            seeking = false
        } else if new.distance > 12 && (interacting || (!resized && new.offset < old.offset - 0.1)) {
            // The crown can change the offset without reporting a drag phase.
            follows = false
            deferred = false
            seeking = false
        } else if !interacting && (follows || seeking) && resized {
            return new.endOffset
        }
        return nil
    }

    mutating func setInteracting(_ active: Bool) -> Bool {
        interacting = active
        if active { seeking = false; return false }
        defer { deferred = false }
        return follows && deferred
    }

    mutating func shouldScrollForUpdate() -> Bool {
        guard follows else { return false }
        if interacting { deferred = true; return false }
        return true
    }
}
