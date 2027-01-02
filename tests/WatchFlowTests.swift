import Foundation

@main struct WatchFlowTests {
    static func main() {
        for mode in WatchSendPreference.allCases {
            precondition(mode.delivery(running: false, longPress: false) == .queue)
            precondition(mode.delivery(running: true, longPress: true) == nil)
        }
        precondition(WatchSendPreference.choose.delivery(running: true, longPress: false) == nil)
        precondition(WatchSendPreference.queue.delivery(running: true, longPress: false) == .queue)
        precondition(WatchSendPreference.steer.delivery(running: true, longPress: false) == .steer)
        let position = ReadingCheckpoint()
        precondition(position.resume(now: 30) == nil)
        position.track(172, following: false)
        position.suspend(now: 45)
        position.track(880, following: true)
        position.suspend(now: 50)
        precondition(position.resume(now: 82) == 172)
        position.track(880, following: true)
        position.suspend(now: 90)
        precondition(position.resume(now: 95) == nil)
        position.track(320, following: false)
        position.suspend(now: 100)
        precondition(position.resume(now: 401) == nil)
        precondition(DraftEdit.append("第一行\n第二行", to: "保留", quote: true) == "保留\n> 第一行\n> 第二行\n")
        precondition(DraftEdit.append("新内容", to: "旧内容", quote: false) == "旧内容\n新内容")
        precondition(DraftEdit.append(" ", to: "原稿", quote: false) == "原稿")
        print("Watch preferences, warm reading and non-destructive draft edits passed")
    }
}
