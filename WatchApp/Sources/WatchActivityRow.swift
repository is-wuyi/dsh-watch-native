import SwiftUI

/// Renders one folded transcript item. Ordinary rows keep their original view;
/// consecutive tool calls/results share a compact, expandable header whose
/// expanded body is the untouched sequence of original rows.
struct WatchActivityRow: View {
    let group: WatchActivityGroup
    @State private var expanded = false

    init(group: WatchActivityGroup) {
        self.group = group
    }

    @ViewBuilder
    var body: some View {
        switch group.kind {
        case .row:
            if let row = group.rows.first {
                WatchChatEventRow(event: row.event)
            }
        case .tools:
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    header
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text(expanded ? "收起工具详情" : "展开工具详情"))
                if expanded {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(group.rows) { row in
                            WatchChatEventRow(event: row.event)
                        }
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: group.hasError ? "exclamationmark.triangle" : "wrench.and.screwdriver")
                .font(.caption)
                .foregroundStyle(group.hasError ? Color.red : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(group.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    if let errorSummary = group.errorSummary {
                        Text(errorSummary)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color.red)
                            .lineLimit(1)
                    }
                }
                if !group.nameSummary.isEmpty {
                    Text(group.nameSummary)
                        .font(.caption2)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
                if let preview = group.errorPreview {
                    Text(preview)
                        .font(.caption2)
                        .foregroundStyle(Color.red)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }
}
