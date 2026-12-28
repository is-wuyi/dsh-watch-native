import Foundation

@main
struct FollowTests {
    static func main() {
        func frame(_ y: CGFloat, _ extent: CGFloat = 800) -> ChatViewport {
            ChatViewport(offset: y, content: extent, height: 240)
        }
        var follow = ChatFollowState()
        follow.observe(from: frame(0, 0), to: frame(0, 140))
        precondition(follow.follows && follow.shouldScrollForUpdate())
        follow.observe(from: frame(560), to: frame(560, 900))
        precondition(follow.shouldScrollForUpdate(), "Growth is not scrolling up")
        _ = follow.setInteracting(true)
        precondition(!follow.shouldScrollForUpdate())
        follow.observe(from: frame(660, 900), to: frame(610, 900))
        precondition(!follow.setInteracting(false))
        precondition(!follow.follows && !follow.shouldScrollForUpdate())
        follow.observe(from: frame(610, 900), to: frame(610, 1200))
        precondition(!follow.follows, "Streaming must not move a reader")
        follow.observe(from: frame(610, 1200), to: frame(950, 1200))
        precondition(!follow.follows, "An incomplete jump is not an arrival")
        follow.observe(from: frame(950, 1200), to: frame(959, 1200))
        precondition(follow.follows, "Manual and programmatic arrival are equivalent")
        follow.observe(from: frame(959, 1200), to: frame(929, 1200))
        precondition(!follow.follows, "Crown-only offset changes must detach")
        follow.observe(from: frame(929, 1200), to: frame(960, 1200))
        _ = follow.setInteracting(true)
        precondition(!follow.shouldScrollForUpdate())
        precondition(follow.setInteracting(false), "Flush one deferred update at the tail")
        var initial = ChatFollowState()
        precondition(initial.observe(from: frame(0, 0), to: frame(350)) == 560, "Correct the estimated first layout")
        precondition(initial.observe(from: frame(350), to: frame(560)) == nil)
        precondition(initial.observe(from: frame(560), to: frame(560, 910)) == 670)
        _ = initial.setInteracting(true)
        precondition(initial.observe(from: frame(560, 910), to: frame(400, 940)) == nil)
        _ = initial.setInteracting(false)
        precondition(initial.observe(from: frame(400, 940), to: frame(400, 1150)) == nil)
        initial.requestJump()
        precondition(!initial.follows, "The tap alone must not hide the control")
        precondition(initial.observe(from: frame(400, 1150), to: frame(910, 1210)) == 970)
        precondition(initial.observe(from: frame(910, 1210), to: frame(970, 1210)) == nil)
        precondition(initial.follows)
        print("Chat follow: all checks passed")
    }
}
