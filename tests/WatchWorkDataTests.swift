import Foundation

@main struct WorkDataTests {
    static func main() throws {
        let json = #"""
        {"ok":true,"work":{"sessionId":"x","capabilities":["goal.pause","retry"],"trees":[{"id":"a","title":"plan"}],"treeId":"a",
         "tasks":[{"id":"s","parent":"a","title":"One","status":"active","done":[1,2]},
                  {"id":"a","title":"Plan","status":"active"}, {"id":"b","parent":"a","title":"Two","status":"done"},
                  {"id":"s","title":"Duplicate","status":"active"},{"id":"t","parent":"t","title":"Cycle","status":"active"},
                  {"id":"c","parent":"missing","title":"Orphan","status":"blocked"}],
         "goal":{"id":"old","revision":8,"objective":"test","phase":"active","activation":"disarmed","roundsStarted":1,"maxGoalRounds":3},
         "reports":[],"queue":[],"running":false,"retrySeq":82}}
        """#
        let response = try JSONDecoder().decode(WatchWorkResponse.self, from: Data(json.utf8))
        let work = response.work!
        precondition(work.lines(openOnly: false).map(\.id) == ["a", "s", "b", "c", "t"])
        precondition(work.lines(openOnly: true).map(\.id) == ["a", "s", "c", "t"])
        precondition(work.lines(openOnly: true)[1].depth == 1 && work.tasks[0].progress == 0.5)
        precondition(work.canRetry && work.goal!.canResume)
        let body = WatchWorkChange.resume(work.goal!).body(sessionID: "x")
        precondition(body["goalId"] as? String == "old" && body["revision"] as? Int == 8)
        precondition(body["confirmed"] as? Bool == true && body["op"] as? String == "goal.resume")
        let clear = WatchWorkChange.priority("a", work.tasks[0], nil).body(sessionID: "x")
        precondition(clear["priority"] is NSNull && JSONSerialization.isValidJSONObject(clear))
        precondition(WatchWorkChange.fork(5).body(sessionID: "x")["atSeq"] as? Int == 5)
        let legacy = #"{"state":{"queue":[{"id":"q","placement":"queued","content":[{"type":"text","text":"watch"},{"type":"image"}]}],"running":true}}"#
        let fallback = try JSONDecoder().decode(WatchQueueStatus.self, from: Data(legacy.utf8)).readOnly(session: "x")
        precondition(!fallback.canRetry && fallback.capabilities.isEmpty && !fallback.queue[0].editable)
        precondition(fallback.queue[0].text == "watch [附件]")
        print("Task hierarchy, stale protection, queue fallback and goal states passed")
    }
}
