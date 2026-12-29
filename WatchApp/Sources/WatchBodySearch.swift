import SwiftUI

/// Local filtering is instant. Only the explicit body-search action sends a query.
struct WatchBodySearch: View {
    let query: String
    let desk: WatchDesk
    @EnvironmentObject private var app: WatchAppModel
    @State private var response: DSHSearchResponse?
    @State private var error: String?
    @State private var searching = false
    @State private var request = 0

    var body: some View {
        Section {
            Button { request += 1 } label: {
                Label(searching ? "搜索中…" : "搜索消息正文", systemImage: "text.magnifyingglass")
                    .font(.footnote)
            }
            .disabled(searching)
            if let error {
                Text(error).font(.caption2).foregroundStyle(.secondary)
            }
            if let response {
                let hits = desk.matches(response.items ?? [])
                if hits.isEmpty { Text("正文中没有匹配的会话").font(.caption2).foregroundStyle(.secondary) }
                ForEach(hits) { hit in
                    NavigationLink(value: WatchRoute(sessionId: hit.id, title: hit.entry.session.effectiveTitle)) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(hit.entry.session.effectiveTitle).font(.footnote.weight(.medium)).lineLimit(2)
                            if !hit.snippet.isEmpty { Text(hit.snippet).font(.caption2).foregroundStyle(.secondary).lineLimit(3) }
                        }
                    }
                }
                if response.hasMore == true { Text("仅列出部分结果，请缩小搜索范围").font(.caption2) }
            }
        }
        .task(id: request) {
            guard request > 0, let client = app.client else { return }
            let ticket = request
            searching = true
            error = nil
            defer { if ticket == request { searching = false } }
            do {
                let result = try await client.search(query: query)
                guard !Task.isCancelled, client === app.client, ticket == request else { return }
                response = result
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled, client === app.client, ticket == request else { return }
                response = nil
                let disabled = error.localizedDescription.localizedCaseInsensitiveContains("disabled")
                self.error = (disabled ? "主机未开启全文搜索。" : "正文搜索暂不可用。") + "可进会话点「… → 查找与引用」。"
            }
        }
    }
}
