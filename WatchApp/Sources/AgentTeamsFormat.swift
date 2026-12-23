import SwiftUI

enum AgentTeamsFormat {
    static func phaseText(_ phase: String?) -> String {
        switch (phase ?? "").lowercased() {
        case "running", "active": return "运行中"
        case "paused": return "已暂停"
        case "halted", "stopped": return "已停止"
        case "completed", "done": return "已完成"
        case "planning", "staged": return "规划中"
        case "archived": return "已归档"
        case "failed", "error": return "异常"
        case "idle": return "空闲"
        case "": return "未知"
        default: return phase ?? "未知"
        }
    }

    static func phaseColor(_ phase: String?) -> Color {
        switch (phase ?? "").lowercased() {
        case "running", "active": return .green
        case "paused", "planning", "staged": return .orange
        case "halted", "stopped", "failed", "error": return .red
        case "completed", "done": return .blue
        default: return .secondary
        }
    }

    static func runtimeText(_ status: String) -> String {
        switch status.lowercased() {
        case "running", "active": return "运行中"
        case "paused": return "已暂停"
        case "halted", "stopped": return "已停止"
        case "idle": return "空闲"
        default: return status
        }
    }

    static func memberStatusText(_ member: DSHTeamMember) -> String {
        let status = (member.status ?? "").lowercased()
        let activity = (member.activity ?? "").lowercased()
        switch status {
        case "working", "running", "active", "in_progress": return "工作中"
        case "idle": return activity == "working" ? "工作中" : "空闲"
        case "failed", "error": return "失败"
        case "completed", "done": return "已完成"
        case "waiting", "pending": return "等待中"
        case "":
            switch activity {
            case "working": return "工作中"
            case "idle": return "空闲"
            default: return "未知"
            }
        default: return member.status ?? status
        }
    }

    static func memberColor(_ member: DSHTeamMember) -> Color {
        let status = (member.status ?? "").lowercased()
        let activity = (member.activity ?? "").lowercased()
        if ["working", "running", "active", "in_progress"].contains(status) || (status == "idle" && activity == "working") { return .green }
        if ["failed", "error"].contains(status) { return .red }
        if ["waiting", "pending"].contains(status) { return .orange }
        if ["completed", "done"].contains(status) { return .blue }
        return .secondary
    }

    static func taskStateText(_ state: String) -> String {
        switch state.lowercased() {
        case "open", "pending": return "待处理"
        case "claimed": return "已领取"
        case "in_progress", "running", "active": return "进行中"
        case "blocked": return "阻塞"
        case "completed", "done": return "已完成"
        case "failed", "error": return "失败"
        case "cancelled", "canceled": return "已取消"
        case "": return "未知"
        default: return state
        }
    }

    static func taskIcon(_ state: String) -> String {
        switch state.lowercased() {
        case "completed", "done": return "checkmark.circle.fill"
        case "failed", "error": return "exclamationmark.circle.fill"
        case "blocked": return "exclamationmark.triangle.fill"
        case "in_progress", "running", "active", "claimed": return "clock.fill"
        default: return "circle"
        }
    }

    static func taskColor(_ state: String) -> Color {
        switch state.lowercased() {
        case "completed", "done": return .blue
        case "failed", "error", "blocked": return .red
        case "in_progress", "running", "active", "claimed": return .green
        case "cancelled", "canceled": return .secondary
        default: return .orange
        }
    }
}
