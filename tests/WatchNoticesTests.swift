import Foundation

@main
struct WatchNoticesTests {
    static func decode<T: Decodable>(_ json: String) -> T {
        try! JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    static func status(_ json: String) -> DSHSessionStatus {
        decode(json)
    }

    static func event(_ json: String) -> DSHChatEvent {
        decode(json)
    }

    static func main() {
        // Baseline refresh records current pending attention without replaying history.
        let baseHome: DSHHome = decode(#"""
        {"workspaces":[{"id":"w1","title":"工作","sessions":[
          {"id":"s1","title":"整理旅行","updatedAt":100,"running":true},
          {"id":"s2","title":"写代码","updatedAt":90,"running":true},
          {"id":"s3","title":"空闲","updatedAt":80,"running":false},
          {"id":"s4","title":"待答","updatedAt":70,"running":true}
        ]}],"ungrouped":[]}
        """#)
        let baseStates: [String: DSHSessionStatus] = [
            "s1": status(#"{"running":true,"pendingInput":["approval"]}"#),
            "s2": status(#"{"running":true,"pendingInput":[]}"#),
            "s4": status(#"{"running":true,"pendingInput":["question"]}"#)
        ]
        var notices = WatchNotices()
        notices.refresh(home: baseHome, states: baseStates)
        precondition(notices.notices.count == 2 && notices.unreadCount == 2)
        precondition(notices.notices.allSatisfy { $0.kind.isPending })
        precondition(notices.notices.filter { $0.kind == .approval }.count == 1)
        precondition(notices.notices.filter { $0.kind == .question }.count == 1)
        precondition(notices.notices.first { $0.kind == .approval }?.kind.label == "待审批")
        precondition(notices.notices.first { $0.kind == .question }?.kind.label == "待回答")
        precondition(notices.notices.first { $0.sessionID == "s1" }?.title == "整理旅行")
        notices.refresh(home: baseHome, states: baseStates)
        precondition(notices.notices.count == 2 && notices.unreadCount == 2)
        notices.markAllRead()
        precondition(notices.unreadCount == 0)
        notices.refresh(home: baseHome, states: baseStates)
        precondition(notices.notices.count == 2 && notices.unreadCount == 0)

        // Incremental refresh: a running session stops, hints clear, rename does not alert.
        let clearedStates: [String: DSHSessionStatus] = [
            "s1": status(#"{"running":false,"pendingInput":[]}"#),
            "s2": status(#"{"running":true,"pendingInput":[]}"#),
            "s3": status(#"{"running":false,"pendingInput":[]}"#),
            "s4": status(#"{"running":true,"pendingInput":[]}"#)
        ]
        notices.refresh(home: baseHome, states: clearedStates)
        precondition(notices.notices.count == 1 && notices.unreadCount == 1)
        precondition(notices.notices[0].kind == .ended && notices.notices[0].kind.label == "已结束")
        precondition(notices.notices[0].sessionID == "s1")
        notices.received(sessionID: "s1", title: "整理旅行", event: event(#"{"type":"turn/end","sessionSeq":10,"reason":{"kind":"completed"}}"#))
        precondition(notices.notices.count == 1 && notices.unreadCount == 1)
        let renamedHome: DSHHome = decode(#"""
        {"workspaces":[{"id":"w1","title":"工作","sessions":[
          {"id":"s1","title":"改名后","updatedAt":110,"running":false},
          {"id":"s2","title":"写代码","updatedAt":90,"running":true},
          {"id":"s3","title":"空闲","updatedAt":80,"running":false},
          {"id":"s4","title":"待答","updatedAt":70,"running":true}
        ]}],"ungrouped":[]}
        """#)
        notices.refresh(home: renamedHome, states: clearedStates)
        precondition(notices.notices.count == 1 && notices.unreadCount == 1)
        precondition(notices.notices[0].title == "改名后")

        let grownHome: DSHHome = decode(#"""
        {"workspaces":[{"id":"w1","title":"工作","sessions":[
          {"id":"s1","title":"改名后","updatedAt":110,"running":false},
          {"id":"s2","title":"写代码","updatedAt":90,"running":true},
          {"id":"s3","title":"空闲","updatedAt":80,"running":false},
          {"id":"s4","title":"待答","updatedAt":70,"running":true},
          {"id":"s5","title":"新任务","updatedAt":120,"running":true},
          {"id":"s6","title":"新空闲","updatedAt":60,"running":false}
        ]}],"ungrouped":[]}
        """#)
        var grownStates = clearedStates
        grownStates["s5"] = status(#"{"running":true,"pendingInput":[]}"#)
        grownStates["s6"] = status(#"{"running":false,"pendingInput":[]}"#)
        notices.refresh(home: grownHome, states: grownStates)
        precondition(notices.notices.count == 2 && notices.unreadCount == 2)
        let started = notices.notices.filter { $0.kind == .started }
        precondition(started.count == 1 && started[0].sessionID == "s5" && started[0].title == "新任务")
        precondition(started[0].kind.label == "开始运行")
        precondition(notices.notices.filter { $0.sessionID == "s6" }.isEmpty)
        var s5Done = grownStates
        s5Done["s5"] = status(#"{"running":false,"pendingInput":[]}"#)
        notices.refresh(home: grownHome, states: s5Done)
        let s5Notices = notices.notices.filter { $0.sessionID == "s5" }
        precondition(s5Notices.filter { $0.kind == .ended }.count == 1)
        precondition(s5Notices.contains { $0.kind == .ended && $0.kind.label == "已结束" })
        precondition(!s5Notices.map { $0.kind.label + ($0.detail ?? "") }.joined().contains("成功"))

        // A snapshot is a baseline: history is marked seen and never raises notices.
        var snapNotices = WatchNotices()
        let snapshot = event(#"""
        {"type":"snapshot","events":[
          {"type":"user/message","sessionSeq":1,"content":[{"type":"text","text":"旧问题"}]},
          {"type":"assistant/message","sessionSeq":2,"content":[{"type":"text","text":"旧回复"}]},
          {"type":"turn/start","sessionSeq":3},
          {"type":"turn/end","sessionSeq":4,"reason":{"kind":"completed"}}
        ]}
        """#)
        snapNotices.received(sessionID: "s1", title: "旧会话", event: snapshot)
        precondition(snapNotices.notices.isEmpty && snapNotices.unreadCount == 0)
        snapNotices.received(sessionID: "s1", title: "旧会话", event: event(#"{"type":"assistant/message","sessionSeq":2,"content":[{"type":"text","text":"旧回复"}]}"#))
        precondition(snapNotices.notices.isEmpty)
        var snapPending = WatchNotices()
        let snapInteraction = event(#"""
        {"type":"snapshot","events":[
          {"type":"assistant/message","sessionSeq":2,"content":[{"type":"text","text":"历史"}]},
          {"type":"interaction","id":"snap-q","kind":"question","questions":[{"id":"q-1","question":"现在选哪个？"}]}
        ]}
        """#)
        snapPending.received(sessionID: "s1", title: "快照", event: snapInteraction)
        precondition(snapPending.notices.count == 1 && snapPending.unreadCount == 1)
        precondition(snapPending.notices[0].kind == .question && snapPending.notices[0].detail == "现在选哪个？")

        // Replies are deduplicated, bounded, omit reasoning and keep read state on replay.
        var replyNotices = WatchNotices()
        let longText = String(repeating: "长", count: 200) + "END_MARK"
        let replyEvent = event(#"{"type":"assistant/message","sessionSeq":7,"content":[{"type":"text","text":"\#(longText)"},{"type":"reasoning","text":"PRIVATE_REASONING"}]}"#)
        replyNotices.received(sessionID: "s1", title: "会话一", event: replyEvent)
        precondition(replyNotices.notices.count == 1 && replyNotices.unreadCount == 1)
        let replyNotice = replyNotices.notices[0]
        precondition(replyNotice.kind == .reply && replyNotice.kind.label == "新回复")
        precondition(replyNotice.sessionID == "s1" && replyNotice.title == "会话一")
        precondition((replyNotice.detail ?? "").count <= 60)
        precondition(replyNotice.detail?.contains("END_MARK") == false)
        precondition(replyNotice.detail?.contains("PRIVATE_REASONING") == false)
        replyNotices.received(sessionID: "s1", title: "会话一", event: replyEvent)
        precondition(replyNotices.notices.count == 1 && replyNotices.unreadCount == 1)
        replyNotices.markRead(replyNotice.id)
        precondition(replyNotices.unreadCount == 0)
        replyNotices.received(sessionID: "s1", title: "会话一", event: replyEvent)
        precondition(replyNotices.notices.count == 1 && replyNotices.unreadCount == 0)
        precondition(replyNotices.notices[0].isRead)
        let noSeqEvent = event(#"{"type":"assistant/message","messageId":"m1","content":[{"type":"text","text":"同一条"}]}"#)
        replyNotices.received(sessionID: "s2", title: "会话二", event: noSeqEvent)
        replyNotices.received(sessionID: "s2", title: "会话二", event: noSeqEvent)
        precondition(replyNotices.notices.filter { $0.sessionID == "s2" }.count == 1)
        precondition(replyNotices.notices.filter { $0.sessionID == "s2" }[0].title == "会话二")

        // Runs start and end; an end is reported as ended, never as a success.
        var runNotices = WatchNotices()
        let idleHome: DSHHome = decode(#"{"workspaces":[],"ungrouped":[{"id":"r1","title":"运行测试","updatedAt":1,"running":false}]}"#)
        runNotices.refresh(home: idleHome, states: [:])
        precondition(runNotices.notices.isEmpty)
        runNotices.received(sessionID: "r1", title: "运行测试", event: event(#"{"type":"turn/start","sessionSeq":20}"#))
        precondition(runNotices.notices.count == 1 && runNotices.notices[0].kind == .started)
        precondition(runNotices.notices[0].kind.label == "开始运行")
        runNotices.received(sessionID: "r1", title: "运行测试", event: event(#"{"type":"assistant/message","sessionSeq":21,"content":[{"type":"text","text":"结果"}]}"#))
        precondition(runNotices.unreadCount == 2)
        runNotices.received(sessionID: "r1", title: "运行测试", event: event(#"{"type":"turn/end","sessionSeq":22,"reason":{"kind":"completed"}}"#))
        let firstEnds = runNotices.notices.filter { $0.kind == .ended }
        precondition(firstEnds.count == 1 && firstEnds[0].kind.label == "已结束" && firstEnds[0].detail == nil)
        precondition(runNotices.unreadCount == 3)
        runNotices.received(sessionID: "r1", title: "运行测试", event: event(#"{"type":"turn/end","sessionSeq":22,"reason":{"kind":"completed"}}"#))
        precondition(runNotices.notices.count == 3)
        runNotices.received(sessionID: "r1", title: "运行测试", event: event(#"{"type":"turn/start","sessionSeq":30}"#))
        runNotices.received(sessionID: "r1", title: "运行测试", event: event(#"{"type":"turn/end","sessionSeq":31,"reason":{"kind":"error","message":"失败了"}}"#))
        let errorEnd = runNotices.notices.first { $0.kind == .ended }
        precondition(errorEnd?.kind.label == "已结束" && errorEnd?.detail == "失败了")
        precondition(runNotices.notices.filter { $0.kind == .ended }.count == 2)
        runNotices.received(sessionID: "r1", title: "运行测试", event: event(#"{"type":"turn/start","sessionSeq":40}"#))
        runNotices.received(sessionID: "r1", title: "运行测试", event: event(#"{"type":"turn/end","sessionSeq":41,"reason":{"kind":"aborted"}}"#))
        precondition(runNotices.notices[0].kind == .ended && runNotices.notices[0].kind.label == "已结束")
        precondition(runNotices.notices[0].detail == "已停止")
        runNotices.refresh(home: idleHome, states: [:])
        precondition(runNotices.notices.count == 7 && runNotices.unreadCount == 7)

        // A run already active at baseline does not re-announce its start.
        var baselineRun = WatchNotices()
        let runningHome: DSHHome = decode(#"{"workspaces":[],"ungrouped":[{"id":"b1","title":"进行中","updatedAt":1,"running":true}]}"#)
        baselineRun.refresh(home: runningHome, states: [:])
        precondition(baselineRun.notices.isEmpty)
        baselineRun.received(sessionID: "b1", title: "进行中", event: event(#"{"type":"turn/start","sessionSeq":1}"#))
        precondition(baselineRun.notices.isEmpty)
        baselineRun.received(sessionID: "b1", title: "进行中", event: event(#"{"type":"turn/end","sessionSeq":2,"reason":{"kind":"completed"}}"#))
        precondition(baselineRun.notices.count == 1 && baselineRun.notices[0].kind == .ended)
        let b1Done: [String: DSHSessionStatus] = ["b1": status(#"{"running":false,"pendingInput":[]}"#)]
        baselineRun.refresh(home: runningHome, states: b1Done)
        precondition(baselineRun.notices.count == 1)
        baselineRun.received(sessionID: "b1", title: "进行中", event: event(#"{"type":"session-state","running":true,"pendingInput":[]}"#))
        precondition(baselineRun.notices.count == 2 && baselineRun.notices[0].kind == .started)
        baselineRun.received(sessionID: "b1", title: "进行中", event: event(#"{"type":"session-state","running":false,"pendingInput":[]}"#))
        precondition(baselineRun.notices.count == 3 && baselineRun.notices[0].kind == .ended)
        baselineRun.received(sessionID: "b1", title: "进行中", event: event(#"{"type":"session-state","running":false,"pendingInput":[]}"#))
        precondition(baselineRun.notices.count == 3)

        // Pending approvals and questions merge status hints with interaction events.
        var pendingNotices = WatchNotices()
        let pendingHome: DSHHome = decode(#"{"workspaces":[],"ungrouped":[{"id":"p1","title":"审批会话","updatedAt":1,"running":true}]}"#)
        pendingNotices.refresh(home: pendingHome, states: ["p1": status(#"{"running":true,"pendingInput":["approval"]}"#)])
        precondition(pendingNotices.notices.count == 1 && pendingNotices.notices[0].kind == .approval)
        let approvalEvent = event(#"{"type":"interaction","id":"ap1","kind":"approval","toolName":"shell","displayReason":"运行命令","sessionId":"p1"}"#)
        pendingNotices.received(sessionID: "p1", title: "审批会话", event: approvalEvent)
        precondition(pendingNotices.notices.count == 1 && pendingNotices.unreadCount == 1)
        precondition(pendingNotices.notices[0].id == "p1|ix|ap1" && pendingNotices.notices[0].kind == .approval)
        precondition(pendingNotices.notices[0].detail?.contains("shell") == true)
        pendingNotices.received(sessionID: "p1", title: "审批会话", event: approvalEvent)
        precondition(pendingNotices.notices.count == 1 && pendingNotices.unreadCount == 1)
        pendingNotices.markRead(pendingNotices.notices[0].id)
        precondition(pendingNotices.unreadCount == 0)
        pendingNotices.received(sessionID: "p1", title: "审批会话", event: approvalEvent)
        precondition(pendingNotices.notices.count == 1 && pendingNotices.unreadCount == 0)
        pendingNotices.received(sessionID: "p1", title: "审批会话", event: event(#"{"type":"interaction-resolved","id":"ap1","sessionSeq":9}"#))
        precondition(pendingNotices.notices.isEmpty && pendingNotices.unreadCount == 0)
        pendingNotices.received(sessionID: "p1", title: "审批会话", event: event(#"{"type":"interaction","id":"ap1","kind":"approval","toolName":"shell"}"#))
        precondition(pendingNotices.notices.isEmpty)
        let questionEvent = event(#"{"type":"interaction","id":"q1","kind":"question","questions":[{"id":"qq","question":"选哪一个？","header":"选择"}]}"#)
        pendingNotices.received(sessionID: "p1", title: "审批会话", event: questionEvent)
        precondition(pendingNotices.notices.count == 1 && pendingNotices.notices[0].kind == .question)
        precondition(pendingNotices.notices[0].kind.label == "待回答" && pendingNotices.notices[0].detail == "选哪一个？")
        pendingNotices.received(sessionID: "p1", title: "审批会话", event: questionEvent)
        precondition(pendingNotices.notices.count == 1)
        pendingNotices.markRead(sessionID: "p1")
        precondition(pendingNotices.unreadCount == 0)
        pendingNotices.received(sessionID: "p1", title: "审批会话", event: event(#"{"type":"interaction-resolved","id":"q1","sessionSeq":11}"#))
        precondition(pendingNotices.notices.isEmpty && pendingNotices.unreadCount == 0)
        pendingNotices.received(sessionID: "p1", title: "审批会话", event: event(#"{"type":"interaction","id":"other","kind":"approval","sessionId":"p9","sessionSeq":50}"#))
        precondition(pendingNotices.notices.isEmpty)
        pendingNotices.received(sessionID: "p2", title: "状态会话", event: event(#"{"type":"session-state","pendingInput":["question"],"running":false,"sessionSeq":5}"#))
        precondition(pendingNotices.notices.count == 1 && pendingNotices.notices[0].sessionID == "p2" && pendingNotices.notices[0].kind == .question)
        pendingNotices.received(sessionID: "p2", title: "状态会话", event: event(#"{"type":"session-state","pendingInput":[],"running":false,"sessionSeq":6}"#))
        precondition(pendingNotices.notices.isEmpty)

        var multi = WatchNotices()
        let multiHome: DSHHome = decode(#"{"workspaces":[],"ungrouped":[{"id":"m1","title":"多审批","updatedAt":1,"running":true}]}"#)
        multi.refresh(home: multiHome, states: ["m1": status(#"{"running":true,"pendingInput":["approval"]}"#)])
        precondition(multi.notices.count == 1 && multi.unreadCount == 1)
        multi.markAllRead()
        precondition(multi.unreadCount == 0)
        multi.received(sessionID: "m1", title: "多审批", event: event(#"{"type":"interaction","id":"ap2","kind":"approval","toolName":"shell","sessionSeq":1}"#))
        precondition(multi.notices.count == 1 && multi.notices[0].id == "m1|ix|ap2")
        precondition(multi.unreadCount == 0)
        multi.received(sessionID: "m1", title: "多审批", event: event(#"{"type":"interaction","id":"ap3","kind":"approval","toolName":"write","sessionSeq":2}"#))
        precondition(multi.notices.count == 2 && multi.unreadCount == 1)
        multi.received(sessionID: "m1", title: "多审批", event: event(#"{"type":"interaction-resolved","id":"ap2","sessionSeq":3}"#))
        precondition(multi.notices.count == 1 && multi.notices[0].id == "m1|ix|ap3")
        multi.received(sessionID: "m1", title: "多审批", event: event(#"{"type":"interaction-resolved","id":"ap3","sessionSeq":4}"#))
        precondition(multi.notices.isEmpty && multi.unreadCount == 0)

        // History is bounded; pending items survive trimming and full messages are never kept.
        var bounded = WatchNotices()
        bounded.received(sessionID: "keep", title: "待审批", event: event(#"{"type":"interaction","id":"pending1","kind":"approval","toolName":"shell"}"#))
        precondition(bounded.notices.count == 1 && bounded.unreadCount == 1)
        for seq in 1...80 {
            let text = String(repeating: "甲", count: 120) + "FULL_MESSAGE_\(seq)"
            let message = event(#"{"type":"assistant/message","sessionSeq":\#(seq),"content":[{"type":"text","text":"\#(text)"}]}"#)
            bounded.received(sessionID: "s1", title: "会话", event: message)
        }
        let history = bounded.notices.filter { !$0.kind.isPending }
        precondition(history.count == WatchNotices.maxHistory)
        precondition(bounded.notices.contains { $0.id == "keep|ix|pending1" })
        precondition(bounded.notices.count == WatchNotices.maxHistory + 1)
        precondition(history.allSatisfy { ($0.detail ?? "").count <= 60 })
        precondition(history.allSatisfy { ($0.detail ?? "").contains("FULL_MESSAGE_") == false })
        precondition(bounded.unreadCount == WatchNotices.maxHistory + 1)
        let oldestShown = history[history.count - 1]
        bounded.markRead(oldestShown.id)
        precondition(bounded.unreadCount == WatchNotices.maxHistory)
        bounded.markAllRead()
        precondition(bounded.unreadCount == 0)
        let keepHome: DSHHome = decode(#"{"workspaces":[],"ungrouped":[{"id":"keep","title":"待审批","updatedAt":1,"running":false}]}"#)
        bounded.refresh(home: keepHome, states: [:])
        precondition(bounded.notices.count == 1 && bounded.notices[0].sessionID == "keep" && bounded.unreadCount == 0)
        bounded.clear(sessionID: "keep")
        precondition(bounded.notices.isEmpty && bounded.unreadCount == 0)

        // Titles fall back to the shared effective-title rule and follow renames.
        var titleNotices = WatchNotices()
        titleNotices.received(sessionID: "t1", title: "  ", event: event(#"{"type":"assistant/message","sessionSeq":1,"content":[{"type":"text","text":"hi"}]}"#))
        precondition(titleNotices.notices.count == 1 && titleNotices.notices[0].title == "未命名会话")
        titleNotices.received(sessionID: "t1", title: "新标题", event: event(#"{"type":"assistant/message","sessionSeq":2,"content":[{"type":"text","text":"yo"}]}"#))
        precondition(titleNotices.notices.count == 2 && titleNotices.notices.allSatisfy { $0.title == "新标题" })
        var untitled = WatchNotices()
        let untitledHome: DSHHome = decode(#"{"workspaces":[],"ungrouped":[{"id":"u1","title":"  ","updatedAt":1,"running":false}]}"#)
        untitled.refresh(home: untitledHome, states: [:])
        untitled.received(sessionID: "u1", title: "", event: event(#"{"type":"assistant/message","sessionSeq":1,"content":[{"type":"text","text":"hi"}]}"#))
        precondition(untitled.notices.first?.title == "未命名会话")

        // Clearing everything resets the baseline as well.
        var resetNotices = WatchNotices()
        resetNotices.received(sessionID: "z1", title: "会话", event: event(#"{"type":"interaction","id":"r1","kind":"approval"}"#))
        precondition(resetNotices.unreadCount == 1)
        resetNotices.clear()
        precondition(resetNotices.unreadCount == 0 && resetNotices.notices.isEmpty)
        let resetHome: DSHHome = decode(#"{"workspaces":[],"ungrouped":[{"id":"z1","title":"会话","updatedAt":1,"running":true}]}"#)
        resetNotices.refresh(home: resetHome, states: [:])
        precondition(resetNotices.notices.isEmpty)

        print("Watch notices: baseline, incremental refresh, dedupe, pending attention, reads, bounds and wording checks passed")
    }
}
