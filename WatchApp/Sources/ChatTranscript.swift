import SwiftUI

/// The transcript owns the entire display. Only its first and last items
/// need clearance; intervening lines move beneath the floating controls.
struct ChatTranscript<Rows: View>: View {
    @Binding var follow: ChatFollowState
    let update: Int
    let jump: Int
    let endClearance: CGFloat
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        if #available(watchOS 11, *) {
            EdgePositionedTranscript(follow: $follow, update: update, jump: jump) {
                transcript
            }
        } else {
            LegacyTranscript(follow: $follow, update: update, jump: jump) {
                transcript
            }
        }
    }

    private var transcript: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 56).accessibilityHidden(true)
            rows()
                .padding(.horizontal, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
            // This target is outside the lazy stack. It always exists, even
            // when the user has scrolled several pages into history.
            Color.clear.frame(height: endClearance).id(ChatAnchor.end).accessibilityHidden(true)
        }
    }
}

private enum ChatAnchor: Hashable { case end }

@available(watchOS 11, *)
private struct EdgePositionedTranscript<Content: View>: View {
    @Binding var follow: ChatFollowState
    let update: Int
    let jump: Int
    @ViewBuilder let content: () -> Content
    @State private var position = ScrollPosition(edge: .bottom)

    var body: some View {
        ScrollView { content() }
            .scrollIndicators(.hidden)
            .contentMargins(.vertical, 0, for: .scrollContent)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .scrollPosition($position)
            .onScrollGeometryChange(for: ChatViewport.self) { geo in
                ChatViewport(offset: geo.contentOffset.y,
                             content: geo.contentSize.height + geo.contentInsets.bottom,
                             height: geo.containerSize.height)
            } action: { old, current in
                if let target = follow.observe(from: old, to: current) {
                    position.scrollTo(y: target)
                }
                #if WATCH_LAYOUT_SAMPLE
                WatchLayoutProbe.record(current, follows: follow.follows)
                #endif
            }
            .onScrollPhaseChange { _, phase in
                let isUser = phase == .tracking || phase == .interacting || phase == .decelerating
                if follow.setInteracting(isUser) { position.scrollTo(edge: .bottom) }
            }
            .onChange(of: update) { _, _ in
                if follow.shouldScrollForUpdate() { position.scrollTo(edge: .bottom) }
            }
            .onChange(of: jump) { _, _ in
                follow.requestJump()
                // Deliberately unanimated: long jumps need no estimated row
                // heights, animation timeout, or second synthetic tap.
                position.scrollTo(edge: .bottom)
            }
            #if WATCH_LAYOUT_SAMPLE
            .task {
                let mode = ProcessInfo.processInfo.environment["SAMPLE_PAGE"] ?? ""
                guard ["history", "jump", "focus", "voice", "stay", "longJump"].contains(mode) else { return }
                try? await Task.sleep(for: .milliseconds(600))
                position.scrollTo(y: 344)
            }
            #endif
            .chatEdgeToEdge()
    }
}

private extension View {
    @ViewBuilder func chatEdgeToEdge() -> some View {
        #if compiler(>=6.2)
        if #available(watchOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .vertical)
        } else { self }
        #else
        self
        #endif
    }
}

/// watchOS 10 has neither ScrollPosition nor scroll-phase callbacks. Take
/// one consistent snapshot of the whole stack instead of a recycled row.
private struct LegacyTranscript<Content: View>: View {
    @Binding var follow: ChatFollowState
    let update: Int
    let jump: Int
    @ViewBuilder let content: () -> Content
    @State private var previous: ChatViewport?
    @Namespace private var space

    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView {
                    content().background {
                        GeometryReader { stack in
                            Color.clear.preference(key: LegacyViewportKey.self, value:
                                ChatViewport(offset: -stack.frame(in: .named(space)).minY,
                                             content: stack.size.height, height: viewport.size.height))
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .coordinateSpace(name: space)
                .onPreferenceChange(LegacyViewportKey.self) { current in
                    guard let current else { return }
                    if follow.observe(from: previous ?? current, to: current) != nil {
                        proxy.scrollTo(ChatAnchor.end, anchor: .bottom)
                    }
                    previous = current
                }
                .onAppear { proxy.scrollTo(ChatAnchor.end, anchor: .bottom) }
                .onChange(of: update) { _, _ in
                    if follow.shouldScrollForUpdate() { proxy.scrollTo(ChatAnchor.end, anchor: .bottom) }
                }
                .onChange(of: jump) { _, _ in proxy.scrollTo(ChatAnchor.end, anchor: .bottom) }
            }
        }
    }
}

private struct LegacyViewportKey: PreferenceKey {
    static let defaultValue: ChatViewport? = nil
    static func reduce(value: inout ChatViewport?, nextValue: () -> ChatViewport?) {
        if let next = nextValue() { value = next }
    }
}
