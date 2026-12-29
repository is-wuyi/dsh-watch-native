import Foundation

@main
struct WatchDeskTests {
    static func decode<T: Decodable>(_ json: String) -> T {
        try! JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    static func main() {
        let home: DSHHome = decode(#"""
        {"workspaces":[{"id":"a","title":"旅行","sessions":[
          {"id":"1","title":"Spring","updatedAt":50,"running":true},
          {"id":"2","title":"规划","updatedAt":20,"running":true},
          {"id":"3","title":"费用","updatedAt":90,"running":false},
          {"id":"4","title":"  ","updatedAt":19,"running":false,"pinned":true}
        ]}],"ungrouped":[{"id":"1","title":"重复","updatedAt":5,"running":true},
                         {"id":"5","title":"计划","updatedAt":80,"running":true}]}
        """#)
        let waiting: DSHStatusResponse = decode(#"{"state":{"running":true,"queue":null,"pendingInput":["question","approval"]}}"#)
        let done: DSHStatusResponse = decode(#"{"state":{"running":false,"pendingInput":[]}}"#)
        let desk = WatchDesk(home: home, states: ["2": waiting.state, "5": done.state], query: "")
        precondition(desk.groups.map(\.id) == ["pending", "running", "folder/a", "other"])
        precondition(desk.groups.flatMap(\.items).map(\.id) == ["2", "1", "4", "3", "5"])
        precondition(desk.byID["2"]?.attention == .approval && desk.byID["5"]?.running == false)
        precondition(desk.byID["4"]?.session.effectiveTitle == "未命名会话")
        precondition(WatchAttention(["other"]) == nil && WatchAttention(["question"]) == .question)
        precondition(WatchDesk.candidates(home) == ["5", "1", "2"])
        let running = (1...20).map { DSHSession(id: String($0), title: "任务", updatedAt: Double($0), running: true, blank: nil, cwd: nil, pinned: nil) }
        precondition(WatchDesk.candidates(DSHHome(workspaces: [], ungrouped: running, total: 20)) == ["20", "19", "18", "17", "16", "15"])
        let local = WatchDesk(home: home, states: [:], query: "  sPrInG  ")
        precondition(local.groups.flatMap(\.items).map(\.id) == ["1"])
        precondition(WatchDesk(home: home, states: [:], query: "旅行").groups.flatMap(\.items).count == 4)
        let result: DSHSearchResponse = decode(#"{"items":[{"sessionId":"3","snippet":"票价"},{"sessionId":"3"},{"sessionId":"archived"}]}"#)
        let pinned = WatchDesk(home: home, states: [:], query: "", scope: .pinned)
        precondition(pinned.groups.flatMap(\.items).map(\.id) == ["4"])
        precondition(pinned.matches(result.items ?? []).isEmpty)
        let folder = WatchDesk(home: home, states: [:], query: "", scope: .workspace("a"))
        precondition(folder.byID.count == 4 && folder.byID["5"] == nil)
        let active = WatchDesk(home: home, states: ["5":done.state], query: "", scope: .running)
        precondition(active.byID.count == 2 && active.byID["5"] == nil)
        let hits = local.matches(result.items ?? [])
        precondition(hits.count == 1 && hits.first?.snippet == "票价" && hits.first?.id == "3")
        let events: [DSHChatEvent] = decode(#"""
        [{"type":"user/message","sessionSeq":1,"content":[{"type":"text","text":"Apple Watch"}]},
         {"type":"assistant/message","sessionSeq":2,"content":[{"type":"reasoning","text":"private"},{"type":"text","text":"在手表上使用 WATCH"}]},
         {"type":"tool/result","sessionSeq":3,"content":[{"type":"text","text":"private"}]}]
        """#)
        precondition(WatchMessageMatch.search(events, query: "watch").map(\.isUser) == [false, true])
        precondition(WatchMessageMatch.search(events, query: "private").isEmpty)
        precondition(WatchMessageMatch.search(events, query: "手表").count == 1)
        let confirmed: DSHPromptReceipt = decode(#"{"ok":true,"accepted":true,"requestId":"r"}"#)
        precondition(confirmed.confirmed)
        for json in [#"{"ok":false,"accepted":true}"#, #"{"ok":true,"accepted":false}"#, #"{"ok":true}"#] {
            let rejected: DSHPromptReceipt = decode(json)
            precondition(!rejected.confirmed)
        }
        let choice = WatchDelivery(id: 2)
        precondition(choice.applies(to: 2, running: true))
        precondition(!choice.applies(to: 3, running: true) && !choice.applies(to: 2, running: false))
        precondition(DSHPromptMode.queue.rawValue == "queue" && DSHPromptMode.steer.rawValue == "steer")
        print("Watch desk: grouping, bounded reads, search, privacy, receipt and delivery checks passed")
    }
}
