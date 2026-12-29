import SwiftUI

struct WatchHomeView: View {
    @EnvironmentObject private var app: WatchAppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var searchText = ""
    @State private var scope = WatchScope.all
    @State private var choosingScope = false

    private var preferredWorkspace: DSHWorkspace? {
        guard case .workspace(let id) = scope else { return nil }
        return app.workspaces.first { $0.id == id }
    }

    var body: some View {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let desk = WatchDesk(home: app.home, states: app.statuses, query: query, scope: scope)
        List {
            if let message = app.message {
                Section { Text(message).font(.caption2).foregroundStyle(.orange) }
            }
            if !query.isEmpty {
                WatchBodySearch(query: query, desk: desk).id(query)
            }
            if app.home != nil, desk.groups.isEmpty {
                Text(query.isEmpty ? "此处暂无会话，点左上角切换" : "没有匹配的标题或工作区")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(desk.groups) { group in
                Section {
                    ForEach(group.items) { item in
                        NavigationLink(value: WatchRoute(sessionId: item.id, title: item.session.effectiveTitle)) {
                            WatchSessionRow(item: item, showWorkspace: group.isPriority)
                        }
                    }
                } header: {
                    HStack {
                        Text(group.title).lineLimit(1)
                        Spacer(minLength: 3)
                        Text(String(group.items.count)).monospacedDigit()
                    }
                    .foregroundStyle(group.id == "pending" ? Color.orange : Color.secondary)
                }
            }
        }
        .id(scope)
        .navigationTitle(scope.title(in: app.home))
        .searchable(text: $searchText, prompt: "标题或工作区")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { choosingScope = true } label: {
                    Image(systemName: scope == .all ? "line.3.horizontal" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityLabel("切换工作区与设置")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { app.showNewSession = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("新建会话")
            }
        }
        .refreshable { await app.loadHome() }
        .overlay { if app.home == nil && app.isLoadingHome { ProgressView() } }
        .task { if app.home == nil { await app.loadHome() } }
        .task(id: app.homeRevision) { await app.checkActiveSessions() }
        .onChange(of: scenePhase) { old, phase in
            if old != .active, phase == .active, app.path.isEmpty { Task { await app.loadHome() } }
        }
        .onChange(of: app.homeRevision) { _, _ in
            if case .workspace = scope, preferredWorkspace == nil { scope = .all }
        }
        .sheet(isPresented: $app.showNewSession) { WatchNewSessionView(preferred: preferredWorkspace) }
        .sheet(isPresented: $choosingScope) { WatchWorkspacePicker(scope: $scope) }
        #if WATCH_LAYOUT_SAMPLE
        .task {
            if ProcessInfo.processInfo.environment["SAMPLE_PAGE"] == "picker" { choosingScope = true }
        }
        #endif
    }
}

private struct WatchWorkspacePicker: View {
    @EnvironmentObject private var app: WatchAppModel
    @Environment(\.dismiss) private var dismiss
    @Binding var scope: WatchScope

    var body: some View {
        NavigationStack {
            List {
                Section {
                    choice("全部会话", .all, "bubble.left.and.bubble.right")
                    choice("活动中", .running, "waveform")
                    choice("已置顶", .pinned, "pin.fill")
                }
                Section("工作区") {
                    ForEach(app.workspaces) { workspace in
                        choice(workspace.title.isEmpty ? "未命名工作区" : workspace.title, .workspace(workspace.id),
                               "folder", count: workspace.sessions.count)
                    }
                    if let other = app.home?.ungrouped, !other.isEmpty {
                        choice("未分组", .ungrouped, "tray", count: other.count)
                    }
                }
            }
            .navigationTitle("工作区")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("关闭")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { WatchSettingsView() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("设置")
                }
            }
        }
    }

    private func choice(_ name: String, _ option: WatchScope, _ icon: String, count: Int? = nil) -> some View {
        Button {
            scope = option
            dismiss()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(.cyan).frame(width: 17)
                Text(name).font(.footnote).lineLimit(2)
                Spacer(minLength: 2)
                if scope == option { Image(systemName: "checkmark").foregroundStyle(.mint) }
                else if let count { Text(String(count)).font(.caption2).foregroundStyle(.secondary) }
            }
            .accessibilityValue(scope == option ? "已选择" : "")
        }
    }
}

struct WatchSessionRow: View {
    let item: WatchSessionEntry
    let showWorkspace: Bool

    var body: some View {
        let session = item.session
        HStack(spacing: 7) {
            if let attention = item.attention {
                Image(systemName: attention == .approval ? "hand.raised.fill" : "questionmark.bubble.fill")
                    .font(.footnote).foregroundStyle(.orange)
            } else if item.running {
                Image(systemName: "waveform").font(.footnote).foregroundStyle(.mint)
            } else if session.pinned == true {
                Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(session.effectiveTitle).font(.footnote.weight(.medium)).lineLimit(2)
                HStack(spacing: 4) {
                    if let attention = item.attention { Text(attention.label).foregroundStyle(.orange) }
                    Text(showWorkspace ? item.workspace : WatchDateFormat.relative(session.updatedAt))
                        .foregroundStyle(.secondary)
                }
                .font(.caption2).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

struct WatchNewSessionView: View {
    let preferred: DSHWorkspace?
    @State private var creating = false
    @EnvironmentObject private var app: WatchAppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let preferred {
                Section("当前工作区") { createRow(preferred) }
            }
            Section {
                Button { create(nil) } label: {
                    Label("在默认工作区新建", systemImage: "plus.circle.fill")
                }
            }
            let others = app.workspaces.filter { $0.id != preferred?.id }
            if !others.isEmpty {
                Section("选择工作区") {
                    ForEach(others) { workspace in createRow(workspace) }
                }
            }
            if let message = app.message { Text(message).font(.caption2).foregroundStyle(.orange) }
        }
        .disabled(creating)
        .navigationTitle("新建会话")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }.disabled(creating)
            }
        }
    }

    private func createRow(_ workspace: DSHWorkspace) -> some View {
        Button { create(workspace) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(workspace.title.isEmpty ? "未命名工作区" : workspace.title).lineLimit(2)
                Text("\(workspace.sessions.count) 个会话").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func create(_ workspace: DSHWorkspace?) {
        guard !creating else { return }
        creating = true
        Task {
            defer { creating = false }
            if await app.createSession(in: workspace) != nil { dismiss() }
        }
    }
}

struct WatchSettingsView: View {
    @EnvironmentObject private var app: WatchAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showLogoutConfirm = false

    var body: some View {
        List {
            Section("连接") {
                LabeledContent("服务器", value: DSHAuthStore.loadServerURL().host ?? "—")
                if !app.syncMessage.isEmpty {
                    Text(app.syncMessage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Button("退出登录", role: .destructive) {
                    showLogoutConfirm = true
                }
            }
            Section {
                LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
            }
        }
        .navigationTitle("设置")
        .confirmationDialog("退出登录？", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button("退出", role: .destructive) {
                app.signOut()
                dismiss()
            }
            Button("取消", role: .cancel) { }
        }
    }
}

enum WatchDateFormat {
    static func relative(_ timestampMs: Double) -> String {
        guard timestampMs > 0 else { return "—" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: Date(timeIntervalSince1970: timestampMs / 1000), relativeTo: Date())
    }

    static func clock(_ timestampMs: Double) -> String {
        guard timestampMs > 0 else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: timestampMs / 1000))
    }

    static func messageClock(_ timestampMs: Double) -> String {
        guard timestampMs > 0 else { return "" }
        let date = Date(timeIntervalSince1970: timestampMs / 1000)
        let time = clock(timestampMs)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return time }
        if calendar.isDateInYesterday(date) { return "昨天 \(time)" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M/d"
        return "\(formatter.string(from: date)) \(time)"
    }
}
