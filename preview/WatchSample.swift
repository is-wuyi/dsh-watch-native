import SwiftUI
import Foundation

// Compiled instead of DSHWatchApp only in the simulator preview project.
// Deliberately skip bootstrap, keychain, subscriptions and network access.
@main
struct SampleApp: App {
    @State private var path = ["preview"]
    @StateObject private var sample = SampleApp.makeChat()
    @StateObject private var home = SampleApp.makeHome()
    private let page = ProcessInfo.processInfo.environment["SAMPLE_PAGE"] ?? ""

    @MainActor static func makeHome() -> WatchAppModel {
        let model = WatchAppModel()
        let json = #"""
        {"workspaces":[{"id":"outdoors","title":"周末出行","sessions":[
          {"id":"a","title":"确认徒步路线","updatedAt":32,"running":true},
          {"id":"b","title":"整理沿途照片","updatedAt":29,"running":true},
          {"id":"c","title":"周六的天气","updatedAt":0,"running":false,"pinned":true}
        ]}]}
        """#
        model.home = try! JSONDecoder().decode(DSHHome.self, from: Data(json.utf8))
        model.statuses = ["a": DSHSessionStatus(running: true, pendingInput: ["question"])]
        return model
    }

    @MainActor static func makeChat() -> ChatStore {
        let client = DSHClient(baseURL: URL(string: "https://example.invalid")!, token: "")
        let store = ChatStore(client: client, sessionId: "preview", title: "山谷徒步")
        var rows = [
            ("user/message", "日落前想走一条轻松点的路线，怎么安排？"),
            ("assistant/message", "## 沿溪谷走到白桦林\n\n出发前看一眼西边的云。如果云层已经遮住山脊，就沿着小溪走，不必赶去山顶。\n\n石桥边有一棵老松树。过桥以后向左走，沿途会看到三处浅滩。第二处最宽，适合停下来喝水。"),
            ("assistant/message", "## 林间的光线\n\n下午的阳光会从树梢斜着落下来。你可以把步子放慢一点，看风怎样把树影推到水面上。\n\n沿溪流再走十分钟，会看见一条向右弯的小径。沿着路标走到木桥，就能看见对岸的白桦林。"),
            ("assistant/message", "## 返程提醒\n\n不必等太阳完全落山。林子里天黑得早，最好在日落前四十分钟原路返回。\n\n**最后一段**经过溪边的湿石头，慢一点走。")
        ]
        if ProcessInfo.processInfo.environment["SAMPLE_PAGE"]?.hasPrefix("long") == true {
            rows = Array(repeating: rows, count: 15).flatMap { $0 }
        }
        store.events = rows.enumerated().map { index, row in
            let object: [String: Any] = ["sessionSeq": index + 1, "type": row.0,
                                          "content": [["type": "text", "text": row.1]]]
            let data = try! JSONSerialization.data(withJSONObject: object)
            return try! JSONDecoder().decode(DSHChatEvent.self, from: data)
        }
        store.isConnecting = false
        store.running = true
        return store
    }

    var body: some Scene {
        WindowGroup {
            if page == "desk" || page == "picker" {
                NavigationStack {
                    WatchHomeView().navigationDestination(for: WatchRoute.self) { _ in EmptyView() }
                }
                .environmentObject(home)
                .task { await WatchLayoutProbe.settle(page) }
            } else if page == "finder" {
                WatchMessageFinder(store: sample, query: "木桥") { _ in }
                    .task { await WatchLayoutProbe.settle(page) }
            } else {
                NavigationStack(path: $path) {
                    Text("DSH").navigationDestination(for: String.self) { _ in
                        WatchChatSurface(store: sample)
                    }
                }
            }
        }
    }
}

/// Built in the offline simulator copy only. Measure the SwiftUI viewport,
/// not elapsed time or an assumed row height, when validating navigation.
enum WatchLayoutProbe {
    @MainActor static func checkDelivery() async {
        let client = DSHClient(baseURL: URL(string: "https://example.invalid")!, token: "")
        let store = ChatStore(client: client, sessionId: "delivery", title: "fixture")
        store.running = true
        store.isConnecting = false
        store.draft = "steer"
        let current = WatchDelivery(id: store.runRevision)
        let stale = await store.send(mode: .steer, choice: WatchDelivery(id: current.id + 1))
        precondition(!stale && store.draft == "steer")
        let steered = await store.send(mode: .steer, choice: current)
        precondition(steered && store.draft.isEmpty && store.queueCount == 0)
        store.draft = "reject"
        store.pendingImages = [WatchPendingImage(data: Data([1, 2, 3]), mediaType: "image/png", name: nil)]
        let rejected = await store.send(mode: .queue, choice: current)
        precondition(!rejected && store.draft == "reject" && store.pendingImages.count == 1 && !store.sending)
        store.draft = "queue"
        let queued = await store.send(mode: .queue, choice: current)
        precondition(queued && store.draft.isEmpty && store.pendingImages.isEmpty && store.queueCount == 1)
        try! Data("passed".utf8).write(to: FileManager.default.temporaryDirectory.appendingPathComponent("chat-delivery.txt"))
    }

    static func settle(_ mode: String) async {
        try? await Task.sleep(for: .seconds(1.2))
        if !Task.isCancelled { ready(mode) }
    }

    static func ready(_ mode: String?) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("chat-phase.txt")
        try! (mode ?? "unknown").write(to: file, atomically: true, encoding: .utf8)
    }

    static func recordBottom(_ y: CGFloat) {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("chat-last-line.txt")
        try! String(describing: y).write(to: path, atomically: true, encoding: .utf8)
    }

    static func record(_ viewport: ChatViewport, follows: Bool) {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("chat-viewport.json")
        let value: [String: Any] = ["offset": viewport.offset, "gap": viewport.distance,
                                    "height": viewport.height, "content": viewport.content, "follows": follows]
        try! JSONSerialization.data(withJSONObject: value).write(to: path, options: .atomic)
    }

    @MainActor static func appendReply(to store: ChatStore) async {
        try? await Task.sleep(for: .seconds(2.3))
        for line in ["回程沿着水声往下游走，", "遇到岔路向左。", "\n\n最后一座桥旁有一间小木屋，门口可以稍作休息。"] {
            guard !Task.isCancelled else { return }
            store.liveText += line
            store.scrollTick += 1
            try? await Task.sleep(for: .milliseconds(250))
        }
    }
}

/// Simulator-only URL loader. Assert the outgoing payload before returning a local fixture.
final class WatchSampleProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "example.invalid" && url.path == "/api/prompt" && request.httpMethod == "POST")
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var chunk = [UInt8](repeating: 0, count: 512)
            while true {
                let n = stream.read(&chunk, maxLength: 512)
                if n <= 0 { break }
                data.append(contentsOf: chunk.prefix(n))
            }
        }
        let body = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        let text = body["text"] as! String
        precondition(body["sessionId"] as? String == "delivery")
        precondition(body["mode"] as? String == (text == "steer" ? "steer" : "queue"))
        if text != "steer" { precondition((body["images"] as? [[String: String]])?.first?["data"] == "AQID") }
        let receipt = try! JSONSerialization.data(withJSONObject: ["ok": true, "accepted": text != "reject"])
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: receipt)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
