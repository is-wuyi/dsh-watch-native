import SwiftUI

/// Only presented for a running turn. Closing the sheet never submits a prompt.
struct WatchDeliveryPicker: View {
    let choose: (DSHPromptMode) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Button { choose(.steer) } label: {
                    option("立即引导", "打断本轮，按新要求继续", "bolt.fill", .orange)
                }
                Button { choose(.queue) } label: {
                    option("排队发送", "本轮结束后再处理", "text.append", .cyan)
                }
            }
            .navigationTitle("发送方式")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("保留草稿")
                }
            }
        }
    }

    private func option(_ title: String, _ detail: String, _ icon: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(tint)
                Text(title).font(.headline)
            }
            Text(detail).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 3)
    }
}

/// A hint is not permission to handle an approval delivered to another client.
extension DSHInteraction {
    var inboxTitle: String {
        let label = isApproval ? "审批" : "回答"
        let detail = isApproval ? (toolName ?? reason) : questions.first?.question
        return label + " · " + String((detail ?? label).prefix(32))
    }
}
