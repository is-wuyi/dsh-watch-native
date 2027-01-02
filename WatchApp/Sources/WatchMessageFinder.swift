import SwiftUI

/// Take a snapshot so finding older messages never moves the live chat viewport.
struct WatchMessageFinder: View {
    let client: DSHClient
    let sessionID: String
    let insert: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var messages: [DSHChatEvent]
    @State private var hasOlder: Bool
    @State private var query: String
    @State private var loading = false
    @State private var error: String?

    init(store: ChatStore, query: String = "", insert: @escaping (String) -> Void) {
        client = store.client
        sessionID = store.sessionId
        self.insert = insert
        _query = State(initialValue: query)
        _messages = State(initialValue: store.events)
        _hasOlder = State(initialValue: store.hasOlder)
    }

    var body: some View {
        let hits = WatchMessageMatch.search(messages, query: query)
        NavigationStack {
            List {
                TextField("查找消息", text: $query).font(.footnote)
                Section {
                    if hits.isEmpty {
                        Text("已载入的正文中没有匹配项").font(.caption2).foregroundStyle(.secondary)
                    }
                    ForEach(hits) { hit in
                        NavigationLink {
                            WatchMessageDetail(hit: hit, client: client, sessionID: sessionID, insert: insert)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(hit.isUser ? "你" : "DSH").foregroundStyle(hit.isUser ? Color.cyan : Color.mint)
                                    if let time = hit.event.time {
                                        Text(WatchDateFormat.messageClock(time)).foregroundStyle(.secondary)
                                    }
                                }.font(.caption2)
                                Text(verbatim: hit.snippet).lineLimit(3).font(.footnote)
                            }
                        }
                    }
                } header: {
                    Text(query.isEmpty ? "最近的消息" : "已载入 · \(hits.count) 条匹配")
                }
                if let error { Text(error).font(.caption2).foregroundStyle(.orange) }
                if hasOlder {
                    Button(loading ? "正在读取…" : "再查更早的消息") { Task { await loadOlder() } }
                        .disabled(loading).font(.footnote)
                }
            }
            .navigationTitle("查找与引用")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("关闭查找")
                }
            }
        }
    }

    @MainActor private func loadOlder() async {
        guard !loading, hasOlder else { return }
        guard let before = messages.compactMap(\.sessionSeq).min(), before > 0 else {
            hasOlder = false
            error = "没有可用的历史位置"
            return
        }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let response = try await client.page(sessionId: sessionID, beforeSeq: before)
            var seen = Set<Int>()
            let earlier = (response.events ?? []).filter { event in
                guard let id = event.sessionSeq, id < before else { return false }
                return seen.insert(id).inserted
            }
            messages.insert(contentsOf: earlier, at: 0)
            hasOlder = response.hasMore == true && !earlier.isEmpty
        } catch { self.error = "获取失败，请重试" }
    }
}

struct WatchMessageDetail: View {
    let hit: WatchMessageMatch
    let client: DSHClient
    let sessionID: String
    let insert: (String) -> Void
    @State private var expanded: DSHChatEvent?
    @State private var failed = false
    @State private var edited: String?
    @State private var loading = false

    var body: some View {
        let message = expanded ?? hit.event
        let text = WatchMessageMatch.body(message)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if message.truncated == true {
                    if failed { Text("完整内容暂不可用").font(.caption2).foregroundStyle(.orange) }
                    Button(loading ? "读取中…" : "读取完整消息") { Task { await expand() } }
                        .disabled(loading)
                } else if hit.isUser {
                    TextField("修改文字", text: Binding(get: { edited ?? text }, set: { edited = $0 }))
                        .lineLimit(2).font(.footnote)
                    Button("加入草稿") { insert(edited ?? text) }
                        .disabled((edited ?? text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Text("编辑副本，不改原消息。仅追加文字，不自动发送。")
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    Button("引用到草稿") { insert(DraftEdit.append(text, to: "", quote: true)) }
                        .disabled(text.isEmpty)
                    Text("保留原草稿，不自动发送").font(.caption2).foregroundStyle(.secondary)
                }
                Text(verbatim: text).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 4)
        }
        .navigationTitle(hit.isUser ? "我的消息" : "DSH 回复")
    }

    @MainActor private func expand() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        guard let seq = hit.event.sessionSeq,
              let full = try? await client.fullEvent(sessionId: sessionID, sessionSeq: seq),
              full.type == hit.event.type, full.truncated != true, !WatchMessageMatch.body(full).isEmpty else {
            failed = true
            return
        }
        expanded = full
    }
}
