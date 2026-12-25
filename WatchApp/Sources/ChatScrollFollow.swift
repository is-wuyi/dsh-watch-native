import SwiftUI

struct ChatBottomAnchorPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct ChatViewportHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct ChatScrollSnapshot: Equatable {
    let offsetY: CGFloat
    let contentHeight: CGFloat
    let containerHeight: CGFloat

    var isAtBottom: Bool {
        offsetY + containerHeight >= contentHeight - 24
    }
}

extension View {
    func chatScrollFollowTracking(isFollowing: Binding<Bool>) -> some View {
        modifier(ChatScrollFollowModifier(isFollowing: isFollowing))
    }
}

struct ChatScrollFollowModifier: ViewModifier {
    @Binding var isFollowing: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(watchOS 11.0, *) {
            content.onScrollGeometryChange(for: ChatScrollSnapshot.self) { geometry in
                ChatScrollSnapshot(
                    offsetY: geometry.contentOffset.y,
                    contentHeight: geometry.contentSize.height,
                    containerHeight: geometry.containerSize.height
                )
            } action: { oldValue, newValue in
                handle(previous: oldValue, current: newValue)
            }
        } else {
            content.simultaneousGesture(
                DragGesture().onChanged { _ in
                    if isFollowing { isFollowing = false }
                }
            )
        }
    }

    private func handle(previous: ChatScrollSnapshot, current: ChatScrollSnapshot) {
        if current.isAtBottom {
            if !isFollowing { isFollowing = true }
            return
        }
        if isFollowing, current.offsetY < previous.offsetY - 1 {
            isFollowing = false
        }
    }
}
