import SwiftUI

struct WatchHomeView: View {
    @EnvironmentObject private var app: WatchAppModel
    @State private var searchText = ""

    private var filteredSections: [(workspace: DSHWorkspace, sessions: [DSHSession])] {
        guard let home = app.home else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var sections: [(DSHWorkspace, [DSHSession])] = home.workspaces.compactMap { workspace in
            let sessions = workspace.sessions
                .filter { query.isEmpty || $0.effectiveTitle.lowercased().contains(query) }
                .sorted { lhs, rhs in
                    if (lhs.pinned ?? false) != (rhs.pinned ?? false) { return lhs.pinned ?? false }
                    return lhs.updatedAt > rhs.updatedAt
                }
            return sessions.isEmpty ? nil : (workspace, sessions)
        }
        let ungrouped = (home.ungrouped ?? [])
            .filter { query.isEmpty || $0.effectiveTitle.lowercased().contains(query) }
            .sorted { $0.updatedAt > $1.updatedAt }
        if !ungrouped.isEmpty {
            sections.append((DSHWorkspace(id: "__ungrouped", title: "未分组", path: nil, sessions: []), ungrouped))
        }
        return sections
    }

    var body: some View {
        List {
            if let message = app.message {
                Section {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            if app.home != nil, filteredSections.isEmpty {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: searchText.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                        Text(searchText.isEmpty ? "还没有会话" : "没有匹配的会话")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
            } else {
                ForEach(filteredSections, id: \.workspace.id) { section in
                    Section {
                        ForEach(section.sessions) { session in
                            NavigationLink(value: WatchRoute(sessionId: session.id, title: session.effectiveTitle)) {
                                WatchSessionRow(session: session)
                            }
                        }
                    } header: {
                        Text(section.workspace.title.isEmpty ? "未命名工作区" : section.workspace.title)
                            .lineLimit(1)
                    }
                }
            }
        }
        .navigationTitle("DSH")
        .searchable(text: $searchText, prompt: "搜索会话")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 8) {
                    Button {
                        app.showNewSession = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    Button {
                        app.showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
        }
        .refreshable { await app.loadHome() }
        .overlay {
            if app.home == nil && app.isLoadingHome {
                ProgressView()
            }
        }
        .task {
            if app.home == nil { await app.loadHome() }
        }
        .sheet(isPresented: $app.showNewSession) {
            WatchNewSessionView()
        }
        .sheet(isPresented: $app.showSettings) {
            WatchSettingsView()
        }
    }
}

struct WatchSessionRow: View {
    let session: DSHSession

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(session.running ? Color.green : Color.secondary.opacity(0.35))
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.effectiveTitle)
                    .font(.footnote.weight(.medium))
                    .lineLimit(2)
                Text(session.running ? "回复中" : WatchDateFormat.relative(session.updatedAt))
                    .font(.caption2)
                    .foregroundStyle(session.running ? .green : .secondary)
                    .lineLimit(1)
            }
            if session.pinned ?? false {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct WatchNewSessionView: View {
    @EnvironmentObject private var app: WatchAppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                Button {
                    Task {
                        let created = await app.createSession(in: nil)
                        if created != nil { dismiss() }
                    }
                } label: {
                    Label("在默认工作区新建", systemImage: "plus.circle.fill")
                }
            }
            if !app.workspaces.isEmpty {
                Section("选择工作区") {
                    ForEach(app.workspaces) { workspace in
                        Button {
                            Task {
                                let created = await app.createSession(in: workspace)
                                if created != nil { dismiss() }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(workspace.title.isEmpty ? "未命名工作区" : workspace.title)
                                    .lineLimit(2)
                                Text("\(workspace.sessions.count) 个会话")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("新建会话")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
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
                LabeledContent("版本", value: "0.1.0")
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
