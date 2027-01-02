import SwiftUI

struct WatchTimelinePanel: View {
    @EnvironmentObject private var model: WatchWorkModel
    @State private var openOnly = true

    var body: some View {
        List {
            if let work = model.work {
                let rows = work.lines(openOnly: openOnly)
                if work.trees.count > 1 {
                    NavigationLink { WatchTreeList() } label: {
                        Label(work.treeTitle ?? "切换任务树", systemImage: "rectangle.stack").font(.footnote)
                    }
                }
                Section {
                    if rows.isEmpty {
                        Text(work.tasks.isEmpty ? "此会话暂无任务树" : "没有未完成的任务").font(.footnote)
                    }
                    ForEach(rows) { line in
                        NavigationLink { WatchTaskDetail(itemID: line.id) } label: {
                            TaskLine(line: line)
                        }
                    }
                } header: {
                    Text(openOnly ? "未完成 · \(rows.count)" : "全部 · \(rows.count)")
                }
                if !work.tasks.isEmpty {
                    Button(openOnly ? "查看全部任务" : "只看未完成") { openOnly.toggle() }.font(.footnote)
                }
                if !work.reports.isEmpty {
                    Section("最近报告") {
                        ForEach(work.reports) { report in
                            NavigationLink {
                                ScrollView { Text(verbatim: report.summary).font(.footnote) }.navigationTitle("进度报告")
                            } label: {
                                Text(verbatim: report.summary).font(.footnote).lineLimit(3)
                            }
                        }
                    }
                }
            }
            if let problem = model.problem { Text(problem).font(.caption2).foregroundStyle(.orange) }
        }
        .navigationTitle("任务树")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { WorkRefresh() } }
    }
}

private struct WatchTreeList: View {
    @EnvironmentObject private var model: WatchWorkModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List {
            ForEach(model.work?.trees ?? []) { tree in
                Button(tree.title) {
                    Task { await model.read(tree: tree.id); dismiss() }
                }
                .font(.footnote)
            }
        }
        .navigationTitle("选择任务树")
    }
}

private struct TaskLine: View {
    let line: WatchWorkData.Line
    var body: some View {
        let item = line.item
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if line.depth > 0 { Image(systemName: "arrow.turn.down.right").font(.caption2).foregroundStyle(.secondary) }
                Text(item.title).font(.footnote.weight(line.leaf ? .regular : .bold)).lineLimit(2)
            }
            HStack(spacing: 4) {
                Text(item.stateLabel).foregroundStyle(tint)
                if let priority = item.priority { Text(priority).foregroundStyle(.secondary) }
                if line.leaf, let progress = item.progress, progress > 0 && progress < 1 {
                    Text("\(Int(progress * 100))%").monospacedDigit()
                }
            }.font(.caption2)
        }.padding(.leading, CGFloat(min(3, line.depth)) * 4)
    }

    private var tint: Color {
        switch line.item.status {
        case "done": return .mint
        case "blocked": return .orange
        case "active": return .cyan
        default: return .secondary
        }
    }
}

private struct WatchTaskDetail: View {
    @EnvironmentObject private var model: WatchWorkModel
    let itemID: String
    var body: some View {
        List {
            if let data = model.work, let tree = data.treeId, let task = data.tasks.first(where: { $0.id == itemID }) {
                Text(task.title).font(.headline)
                Text(task.stateLabel).font(.caption2).foregroundStyle(.cyan)
                if let note = task.note, !note.isEmpty { Text(verbatim: note).font(.footnote) }
                if task.status != "done" && task.status != "retired" {
                    let pause = task.status != "paused"
                    if model.allows(pause ? "task.pause" : "task.resume") {
                        Button(pause ? "请求暂停" : "请求继续") { model.pending = .control(tree, task, pause: pause) }
                    }
                    if model.allows("task.priority") {
                        Section("优先级") {
                            ForEach(["P0", "P1", "P2", "P3"], id: \.self) { level in
                                Button(level == task.priority ? "✓ " + level : level) {
                                    model.pending = .priority(tree, task, level)
                                }.disabled(task.priority == level)
                            }
                            if task.priority != nil { Button("清除优先级") { model.pending = .priority(tree, task, nil) } }
                        }
                    }
                }
            } else { Text("此任务已移除") }
        }.navigationTitle("任务详情")
    }
}

struct WatchGoalPanel: View {
    @EnvironmentObject private var model: WatchWorkModel
    @State private var objective = ""
    @State private var limit = 3
    var body: some View {
        List {
            if let problem = model.problem { Text(problem).font(.caption2).foregroundStyle(.orange) }
            if let goal = model.work?.goal {
                VStack(alignment: .leading, spacing: 5) {
                    Text(goal.stateLabel).font(.caption2).foregroundStyle(.cyan)
                    Text(verbatim: goal.objective).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    Text("已启动 \(goal.roundsStarted) / \(goal.maxGoalRounds) 轮").font(.caption2).foregroundStyle(.secondary)
                }
                if let reason = goal.reason, !reason.isEmpty { Text(verbatim: reason).font(.footnote).foregroundStyle(.orange) }
                if goal.phase == "active", model.allows("goal.pause") {
                    Button("暂停自动继续") { model.pending = .pause(goal) }
                }
                if goal.canResume && model.allows("goal.resume") {
                    Button("恢复目标") { model.pending = .resume(goal) }
                }
            }
            if model.allows("goal.create"), model.work?.goal == nil || model.work?.goal?.phase == "complete" {
                Section("新目标") {
                    TextField("输入目标", text: $objective)
                    Picker("轮次上限", selection: $limit) {
                        ForEach(1...12, id: \.self) { n in Text("\(n) 轮").tag(n) }
                    }.frame(height: 72)
                    Button("创建目标…") { model.pending = .create(objective, limit) }
                        .disabled(objective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || objective.count > 1000)
                }
            } else if model.work?.goal == nil { Text("当前没有可用目标") }
        }
        .navigationTitle("长期目标")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { WorkRefresh() } }
    }
}

private struct WatchQueueEditor: View {
    @EnvironmentObject private var model: WatchWorkModel
    let item: WatchWorkData.QueueItem
    @State private var replacement: String?
    var body: some View {
        List {
            if let fresh = model.work?.queue.first(where: { $0.id == item.id }) {
                Text(verbatim: fresh.text).font(.footnote)
                if model.allows("queue.edit") && fresh.editable && fresh.text == item.text {
                    TextField("编辑排队消息", text: Binding(get: { replacement ?? item.text }, set: { replacement = $0 }))
                    Button("保存更改…") {
                        if let text = replacement { model.pending = .edit(item.id, text) }
                    }
                    .disabled(replacement == nil || replacement == fresh.text || (replacement ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if model.allows("queue.remove") {
                    Button("移出队列…", role: .destructive) { model.pending = .remove(item.id) }
                }
            } else { Text("消息已离开队列") }
        }.navigationTitle("排队消息")
    }
}

struct WatchQueuePanel: View {
    @EnvironmentObject private var model: WatchWorkModel
    var body: some View {
        List {
            if let work = model.work, !work.queue.isEmpty {
                ForEach(work.queue) { item in
                    NavigationLink { WatchQueueEditor(item: item) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.placement == "steering" ? "本轮引导" : (item.placement == "queued" ? "排队中" : "上下文"))
                                .font(.caption2).foregroundStyle(.cyan)
                            Text(verbatim: item.text).font(.footnote).lineLimit(3)
                        }
                    }
                }
            } else { Text("暂无排队消息").font(.footnote) }
        }
        .navigationTitle("消息队列")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { WorkRefresh() } }
    }
}
