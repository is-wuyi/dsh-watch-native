import SwiftUI

struct AgentTeamsView: View {
    let client: DSHClient
    @Environment(\.dismiss) private var dismiss
    @State private var teams: [DSHTeam] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var lastUpdated: Date?

    var body: some View {
        NavigationStack {
            Group {
                if isLoading && teams.isEmpty {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("正在加载智能体团队…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else if teams.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: errorMessage == nil ? "person.3" : "exclamationmark.triangle")
                            .font(.title3)
                            .foregroundStyle(errorMessage == nil ? Color.gray : Color.orange)
                        Text(errorMessage ?? "没有智能体团队")
                            .font(.caption)
                            .multilineTextAlignment(.center)
                        if errorMessage == nil {
                            Text("在 DSH 会话中启用 Agent Teams 后会自动显示")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        } else {
                            Button("重试") { Task { await load() } }
                                .buttonStyle(.bordered)
                        }
                    }
                    .padding(.horizontal, 8)
                } else {
                    List {
                        if let errorMessage {
                            Section {
                                Text(errorMessage)
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                        Section {
                            ForEach(teams) { team in
                                NavigationLink {
                                    AgentTeamDetailView(team: team, client: client)
                                } label: {
                                    AgentTeamRow(team: team)
                                }
                            }
                        } header: {
                            Text(lastUpdatedText)
                        }
                    }
                    .refreshable { await load() }
                }
            }
            .navigationTitle("智能体团队")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await loadLoop() }
        }
    }

    private var lastUpdatedText: String {
        guard let lastUpdated else { return "自动刷新中" }
        return "更新于 \(WatchDateFormat.clock(lastUpdated.timeIntervalSince1970 * 1000))"
    }

    @MainActor
    private func load(showSpinner: Bool = true) async {
        if showSpinner { isLoading = true }
        defer { if showSpinner { isLoading = false } }
        do {
            let response = try await client.agentTeamsWatch()
            teams = response.teams
            errorMessage = nil
            lastUpdated = Date()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func loadLoop() async {
        await load()
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            if Task.isCancelled { return }
            await load(showSpinner: false)
        }
    }
}

struct AgentTeamRow: View {
    let team: DSHTeam

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle()
                    .fill(AgentTeamsFormat.phaseColor(team.phase))
                    .frame(width: 7, height: 7)
                Text(team.displayName)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
            }
            if let workspace = team.workspace, !workspace.isEmpty {
                Text(workspace)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(spacing: 5) {
                Text(AgentTeamsFormat.phaseText(team.phase))
                    .font(.caption2)
                    .foregroundStyle(AgentTeamsFormat.phaseColor(team.phase))
                Spacer(minLength: 0)
                Text("\(team.memberList.count) 成员 · \(team.taskList.count) 任务")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}
