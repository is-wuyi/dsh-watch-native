import SwiftUI

/// Presented by the parent as a sheet. It owns a NavigationStack, dismisses
/// itself, and only reads the notices it displays.
struct WatchNoticeCenter: View {
    @Binding var notices: WatchNotices
    let open: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss

    init(notices: Binding<WatchNotices>, open: @escaping (String, String) -> Void) {
        self._notices = notices
        self.open = open
    }

    private var rows: [WatchNotice] {
        notices.notices.sorted { lhs, rhs in
            if lhs.kind.isPending != rhs.kind.isPending { return lhs.kind.isPending }
            return lhs.sequence > rhs.sequence
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if rows.isEmpty {
                    emptyView
                } else {
                    noticeList
                }
            }
            .navigationTitle("提醒")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("关闭")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        notices.markAllRead()
                    } label: {
                        Image(systemName: "checkmark.circle")
                    }
                    .disabled(notices.unreadCount == 0)
                    .accessibilityLabel("全部已读")
                }
            }
        }
    }

    private var noticeList: some View {
        List {
            ForEach(rows) { notice in
                row(notice)
            }
        }
    }

    private var emptyView: some View {
        VStack(spacing: 8) {
            Image(systemName: "bell.slash")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text("暂无提醒")
                .font(.headline)
            Text("连接期间，待审批、提问、新回复和运行结束会记录在这里。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ notice: WatchNotice) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Button {
                openNotice(notice)
            } label: {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: icon(for: notice.kind))
                        .font(.footnote)
                        .foregroundStyle(color(for: notice.kind))
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(notice.title)
                            .font(.footnote.weight(notice.isRead ? .regular : .semibold))
                            .lineLimit(2)
                        HStack(spacing: 4) {
                            Text(notice.kind.label)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(color(for: notice.kind))
                            if !notice.isRead {
                                Text("未读")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let detail = notice.detail, !detail.isEmpty {
                            Text(detail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(notice.title)，\(notice.kind.label)")
            .accessibilityValue(notice.isRead ? "已读" : "未读")
            .accessibilityHint("打开会话")

            if !notice.isRead {
                Button {
                    notices.markRead(notice.id)
                } label: {
                    Image(systemName: "checkmark.circle")
                        .font(.footnote).frame(width: 36, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("标为已读")
            }
        }
        .padding(.vertical, 2)
    }

    private func openNotice(_ notice: WatchNotice) {
        notices.markRead(notice.id)
        open(notice.sessionID, notice.title)
        dismiss()
    }

    private func icon(for kind: WatchNotice.Kind) -> String {
        switch kind {
        case .approval: return "hand.raised.fill"
        case .question: return "questionmark.bubble.fill"
        case .reply: return "bubble.left.fill"
        case .started: return "waveform"
        case .ended: return "stop.circle"
        }
    }

    private func color(for kind: WatchNotice.Kind) -> Color {
        switch kind {
        case .approval: return .orange
        case .question: return .blue
        case .reply: return .accentColor
        case .started: return .mint
        case .ended: return .secondary
        }
    }
}
