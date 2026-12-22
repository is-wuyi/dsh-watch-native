import SwiftUI

struct InteractionSheet: View {
    let interaction: DSHInteraction
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: [String: Set<String>] = [:]
    @State private var custom: [String: String] = [:]
    @State private var submitting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if interaction.isApproval {
                    approvalView
                } else {
                    questionView
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 8)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("稍后") { dismiss() }
            }
        }
        .alert("提示", isPresented: Binding(get: { store.alertMessage != nil }, set: { if !$0 { store.alertMessage = nil } })) {
            Button("好", role: .cancel) { }
        } message: {
            Text(store.alertMessage ?? "")
        }
        .onAppear {
            for question in interaction.questions where selected[question.id] == nil {
                selected[question.id] = []
            }
        }
    }

    private var approvalView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(.orange)
                Text("需要审批")
                    .font(.headline)
            }
            if let toolName = interaction.toolName, !toolName.isEmpty {
                Text(interaction.toolName ?? toolName)
                    .font(.footnote.weight(.semibold))
            }
            if let reason = interaction.reason, !reason.isEmpty {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                Task { await decide("allowed-once") }
            } label: {
                Label("允许一次", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(submitting)

            Button {
                Task { await decide("rejected") }
            } label: {
                Label("拒绝", systemImage: "xmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(submitting)

            Button {
                Task { await decide("cancelled") }
            } label: {
                Text("取消本次请求")
            }
            .buttonStyle(.plain)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .disabled(submitting)
        }
    }

    private var questionView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.bubble.fill")
                    .foregroundStyle(.blue)
                Text("需要你的回答")
                    .font(.headline)
            }
            ForEach(interaction.questions) { question in
                VStack(alignment: .leading, spacing: 5) {
                    if let header = question.header, !header.isEmpty {
                        Text(header)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    if let text = question.question, !text.isEmpty {
                        Text(text)
                            .font(.footnote.weight(.medium))
                    }
                    if let detail = question.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let options = question.options, !options.isEmpty {
                        ForEach(options) { option in
                            Button {
                                toggle(question: question, option: option.label)
                            } label: {
                                HStack(alignment: .top, spacing: 5) {
                                    Image(systemName: isSelected(question: question, option: option.label) ? "checkmark.circle.fill" : "circle")
                                        .font(.caption)
                                        .foregroundStyle(isSelected(question: question, option: option.label) ? Color.accentColor : Color.secondary)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(option.label)
                                            .font(.caption)
                                        if let description = option.description, !description.isEmpty {
                                            Text(description)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(6)
                                .background(isSelected(question: question, option: option.label) ? Color.accentColor.opacity(0.16) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        Text("请在下方输入回答")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let intent = question.intent, let approve = intent.approve, let reject = intent.reject {
                        Text("可接受：\(approve) / 拒绝：\(reject)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    TextField("补充回答（可选）", text: Binding(get: { custom[question.id] ?? "" }, set: { custom[question.id] = $0 }))
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .padding(8)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Button {
                Task { await submitQuestion() }
            } label: {
                HStack {
                    if submitting { ProgressView().controlSize(.mini) }
                    Text(submitting ? "提交中…" : "提交回答")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(submitting || !canSubmitQuestion)
            if !canSubmitQuestion {
                Text("每个问题至少选择一个选项或填写补充回答")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                Task { await cancelQuestion() }
            } label: {
                Text("取消提问")
            }
            .buttonStyle(.plain)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .disabled(submitting)
        }
    }

    private var canSubmitQuestion: Bool {
        interaction.questions.isEmpty || interaction.questions.allSatisfy { question in
            let hasSelection = !(selected[question.id] ?? []).isEmpty
            let text = (custom[question.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return hasSelection || !text.isEmpty
        }
    }

    private func isSelected(question: DSHQuestion, option: String) -> Bool {
        selected[question.id]?.contains(option) ?? false
    }

    private func toggle(question: DSHQuestion, option: String) {
        var set = selected[question.id] ?? []
        if question.multiSelect == true {
            if set.contains(option) { set.remove(option) } else { set.insert(option) }
        } else {
            set = [option]
        }
        selected[question.id] = set
    }

    @MainActor
    private func decide(_ outcome: String) async {
        guard !submitting else { return }
        submitting = true
        defer { submitting = false }
        if await store.submitApproval(id: interaction.id, outcome: outcome) {
            dismiss()
        }
    }

    @MainActor
    private func submitQuestion() async {
        guard !submitting, canSubmitQuestion else { return }
        submitting = true
        defer { submitting = false }
        let answers = interaction.questions.map { question in
            DSHAnswerRequest(
                id: question.id,
                selected: Array(selected[question.id] ?? []).sorted(),
                custom: {
                    let value = (custom[question.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return value.isEmpty ? nil : value
                }()
            )
        }
        if await store.submitQuestion(id: interaction.id, answers: answers) {
            dismiss()
        }
    }

    @MainActor
    private func cancelQuestion() async {
        guard !submitting else { return }
        submitting = true
        defer { submitting = false }
        if await store.cancelQuestion(id: interaction.id) {
            dismiss()
        }
    }
}
