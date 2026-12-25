import SwiftUI

struct AgentTeamDetailView: View {
    let team: DSHTeam
    let client: DSHClient
    @State private var showAllTasks = false
    @State private var liveTeam: DSHTeam?

    private var currentTeam: DSHTeam { liveTeam ?? team }

    private var activeTasks: [DSHTeamTask] {
        currentTeam.taskList.filter { task in
            let state = (task.state ?? task.status ?? "").lowercased()
            return !["completed", "cancelled", "done"].contains(state)
        }
    }

    private var completedCount: Int { max(0, currentTeam.taskList.count - activeTasks.count) }

    private var visibleTasks: [DSHTeamTask] {
        if showAllTasks { return currentTeam.taskList }
        return activeTasks
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                headerCard
                if !currentTeam.memberList.isEmpty {
                    sectionTitle("成员")
                    ForEach(currentTeam.memberList, id: \.stableID) { member in
                        AgentTeamMemberCard(member: member)
                    }
                }
                if !currentTeam.taskList.isEmpty {
                    sectionTitle("任务")
                    HStack(spacing: 6) {
                        Text("未完成 \(activeTasks.count)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text("已完成 \(completedCount)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if visibleTasks.isEmpty {
                        Text("没有未完成的任务")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(visibleTasks) { task in
                            AgentTeamTaskRow(task: task)
                        }
                    }
                    Button {
                        showAllTasks.toggle()
                    } label: {
                        Text(showAllTasks ? "只显示未完成任务" : "显示全部 \(currentTeam.taskList.count) 个任务")
                            .font(.caption2)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                if !currentTeam.messageList.isEmpty {
                    sectionTitle("最近消息")
                    ForEach(Array(currentTeam.messageList.enumerated()), id: \.offset) { _, message in
                        AgentTeamMessageRow(message: message)
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 8)
        }
        .navigationTitle(currentTeam.displayName)
        .task { await refreshLoop() }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Circle()
                    .fill(AgentTeamsFormat.phaseColor(currentTeam.phase))
                    .frame(width: 8, height: 8)
                Text(AgentTeamsFormat.phaseText(currentTeam.phase))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AgentTeamsFormat.phaseColor(currentTeam.phase))
                Spacer(minLength: 0)
                if let status = currentTeam.runtimeControl?.status, !status.isEmpty {
                    Text(AgentTeamsFormat.runtimeText(status))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if let workspace = currentTeam.workspace, !workspace.isEmpty {
                Text(workspace)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let description = currentTeam.description, !description.isEmpty {
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(5)
            }
            HStack(spacing: 6) {
                Text("\(currentTeam.memberList.count) 成员")
                Text("\(currentTeam.taskList.count) 任务")
                Text("\(currentTeam.messageList.count) 消息")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @MainActor
    private func refreshLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            if Task.isCancelled { return }
            guard let response = try? await client.agentTeamsWatch(),
                  let updated = response.teams.first(where: { $0.id == team.id }) else { continue }
            liveTeam = updated
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 2)
    }
}

struct AgentTeamMemberCard: View {
    let member: DSHTeamMember

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle()
                    .fill(AgentTeamsFormat.memberColor(member))
                    .frame(width: 7, height: 7)
                Text(member.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let unread = member.unread, unread > 0 {
                    Text("\(unread) 未读")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.orange.opacity(0.25), in: Capsule())
                }
            }
            if let role = member.role, !role.isEmpty {
                Text(role)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 5) {
                Text(AgentTeamsFormat.memberStatusText(member))
                    .font(.caption2)
                    .foregroundStyle(AgentTeamsFormat.memberColor(member))
                Spacer(minLength: 0)
                if let model = member.model, !model.isEmpty {
                    Text(model)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            if let progress = member.progress {
                ProgressView(value: Double(max(0, min(100, progress))), total: 100)
                    .tint(AgentTeamsFormat.memberColor(member))
            }
            if let currentTask = member.currentTask, !currentTask.isEmpty {
                Text("当前任务：\(currentTask)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let error = member.lastError ?? member.spawnError, !error.isEmpty {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct AgentTeamTaskRow: View {
    let task: DSHTeamTask

    private var displayState: String { task.state ?? task.status ?? "" }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: AgentTeamsFormat.taskIcon(displayState))
                .font(.caption2)
                .foregroundStyle(AgentTeamsFormat.taskColor(displayState))
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.subject ?? task.id)
                    .font(.caption)
                    .lineLimit(2)
                HStack(spacing: 5) {
                    Text(task.id)
                    if let assignee = task.assignee, !assignee.isEmpty {
                        Text("· \(assignee)")
                    }
                    Text("· \(AgentTeamsFormat.taskStateText(displayState))")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                if let verdict = task.verdict, !verdict.isEmpty {
                    Text("评审：\(verdict)")
                        .font(.caption2)
                        .foregroundStyle(verdict.lowercased().contains("fail") ? Color.red : Color.gray)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(6)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct AgentTeamMessageRow: View {
    let message: DSHTeamMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(message.from ?? "?")
                    .font(.caption2.weight(.semibold))
                if let to = message.to, !to.isEmpty {
                    Text("→ \(to)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let ts = message.ts {
                    Text(WatchDateFormat.clock(ts > 10_000_000_000 ? ts : ts * 1000))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            if let content = message.content, !content.isEmpty {
                Text(content)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
