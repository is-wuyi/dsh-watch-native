import SwiftUI

/// Only present actions explicitly offered by the owner-authenticated bridge.
/// The older native API is useful for a queue preview but grants no extra rights.
@MainActor final class WatchWorkModel: ObservableObject {
    @Published private(set) var work: WatchWorkData?
    @Published private(set) var reading = false
    @Published private(set) var writing = false
    @Published private(set) var limited = false
    @Published private(set) var problem: String?
    @Published var pending: WatchWorkChange?
    @Published var receipt: String?
    @Published var branch: WatchRoute?
    let store: ChatStore

    init(store: ChatStore) { self.store = store }

    func allows(_ op: String) -> Bool {
        !limited && problem == nil && work?.capabilities.contains(op) == true
    }

    func read(tree: String? = nil) async {
        guard !reading else { return }
        reading = true
        defer { reading = false }
        problem = nil
        do {
            let data = try await store.client.watchWork(sessionID: store.sessionId, tree: tree)
            try Task.checkCancellation()
            work = data
            limited = false
        } catch is CancellationError { return }
        catch DSHClientError.unauthorized { problem = "登录已失效，请重新连接。" }
        catch {
            limited = true
            // The existing adapter has no plan projection. Don’t present a
            // missing API as a real empty goal, or infer state from chat text.
            if work?.sessionId == store.sessionId, work?.capabilities.isEmpty == false {
                problem = "刷新失败。下方是上次结果，操作已禁用。"
                return
            }
            do { work = try await store.client.queueSnapshot(sessionID: store.sessionId) }
            catch { problem = "暂时无法读取主机状态，请刷新。" }
        }
    }

    func apply(_ change: WatchWorkChange) async {
        guard !reading, !writing, allows(change.op) else { return }
        if case .retry = change, store.running || store.canSend || store.sending || !store.interactions.isEmpty {
            receipt = "请先处理当前回复、待办或草稿。未发送重试。"
            return
        }
        writing = true
        defer { writing = false }
        do {
            let result = try await store.client.applyWork(sessionID: store.sessionId, change: change)
            switch result.outcome {
            case "forked":
                if let id = result.childId, !id.isEmpty, id != store.sessionId {
                    branch = WatchRoute(sessionId: id, title: "会话分支")
                    return
                }
                receipt = "请在工作台检查新会话。"
            case "requested": receipt = "请求已送达，实际进度以主机更新为准。"
            case "updated": receipt = "已更新"
            default: receipt = "结果尚未确认。请刷新核对，不要重复提交。"
            }
        } catch DSHClientError.server(let status, _) where status == 409 {
            receipt = "主机状态已改变，未自动重试。请核实最新状态。"
        } catch { receipt = "未确认操作结果，请先刷新核对。" }
        await read(tree: work?.treeId)
    }
}

struct WatchWorkPanel: View {
    @StateObject private var model: WatchWorkModel
    @Environment(\.dismiss) private var dismiss
    let forkAt: Int?
    let onFork: (WatchRoute) -> Void

    init(store: ChatStore, forkAt: Int? = nil, onFork: @escaping (WatchRoute) -> Void) {
        _model = StateObject(wrappedValue: WatchWorkModel(store: store))
        self.forkAt = forkAt
        self.onFork = onFork
    }

    var body: some View {
        NavigationStack {
            List {
                if let problem = model.problem { Text(problem).font(.caption2).foregroundStyle(.orange) }
                if let data = model.work {
                    if !model.limited {
                        if forkAt != nil { branchButton }
                        projectRows(data)
                    }
                    NavigationLink { WatchQueuePanel() } label: {
                        WorkLabel(icon: "text.append", title: "消息队列", detail: "\(data.queue.count) 条待处理", color: .cyan)
                    }
                    if !model.limited {
                        if forkAt == nil { branchButton }
                        if data.canRetry, let seq = data.retrySeq {
                            Button("重试失败回合") { model.pending = .retry(seq) }
                        }
                    }
                }
                if model.limited {
                    Section("当前连接") {
                        Text("主机工作台接口不可用。可查看会话活动，不能管理任务、目标或分支。")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                NavigationLink { WatchRunActivity(store: model.store) } label: {
                    Label("会话活动", systemImage: "clock.arrow.circlepath").font(.footnote)
                }
            }
            .navigationTitle("任务与目标")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("关闭")
                }
                ToolbarItem(placement: .topBarTrailing) { WorkRefresh() }
            }
        }
        .environmentObject(model)
        .disabled(model.writing || model.reading)
        .overlay { if model.writing || model.reading { ProgressView().allowsHitTesting(false) } }
        .task { await model.read() }
        .onChange(of: model.branch) { _, route in if let route { onFork(route) } }
        .confirmationDialog("确认操作", isPresented: Binding(get: { model.pending != nil }, set: {
            if !$0 { model.pending = nil }
        }), titleVisibility: .visible, presenting: model.pending) { change in
            Button(change.label) { Task { await model.apply(change) } }
            Button("取消", role: .cancel) { }
        } message: { change in Text(change.detail) }
        .alert("操作结果", isPresented: Binding(get: { model.receipt != nil }, set: {
            if !$0 { model.receipt = nil }
        })) { Button("好", role: .cancel) { } } message: { Text(model.receipt ?? "") }
    }

    @ViewBuilder private var branchButton: some View {
        if model.allows("session.fork") {
            Button { model.pending = .fork(forkAt) } label: {
                Label(forkAt == nil ? "分叉会话" : "从此消息分叉", systemImage: "arrow.triangle.branch").font(.footnote)
            }
        }
    }

    @ViewBuilder private func projectRows(_ data: WatchWorkData) -> some View {
        let leaves = data.lines(openOnly: false).filter(\.leaf)
        let count = leaves.filter { $0.item.status == "done" }.count
        NavigationLink { WatchTimelinePanel() } label: {
            WorkLabel(icon: "list.bullet.indent", title: "任务树",
                      detail: leaves.isEmpty ? "暂无任务" : "已完成 \(count) / \(leaves.count) 项", color: .mint)
        }
        NavigationLink { WatchGoalPanel() } label: {
            WorkLabel(icon: "target", title: "长期目标",
                      detail: data.goal?.stateLabel ?? (model.allows("goal.create") ? "新建目标" : "暂无目标"), color: .orange)
        }
    }
}

struct WorkLabel: View {
    let icon: String
    let title: String
    let detail: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 19)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.footnote.weight(.semibold)).lineLimit(2)
                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }
}

struct WorkRefresh: View {
    @EnvironmentObject private var model: WatchWorkModel
    var body: some View {
        Button { Task { await model.read(tree: model.work?.treeId) } } label: {
            Image(systemName: "arrow.clockwise")
        }
        .accessibilityLabel("刷新任务信息")
    }
}

private struct WatchRunActivity: View {
    @ObservedObject var store: ChatStore
    var body: some View {
        List {
            Text(store.running ? "正在执行" : "当前空闲").font(.footnote)
            ForEach(store.transcript.reversed()) { group in
                if group.isToolGroup {
                    WatchActivityRow(group: group)
                } else if let row = group.rows.first {
                    let event = row.event
                    WorkLabel(icon: event.type == "user/message" ? "person" : "bubble.left",
                              title: event.type == "user/message" ? "我的输入" : (event.type == "turn/end" ? "运行结束" : "助手回复"),
                              detail: WatchDateFormat.messageClock(event.time ?? 0), color: .cyan)
                }
            }
        }
        .environmentObject(store)
        .navigationTitle("会话活动")
    }
}
