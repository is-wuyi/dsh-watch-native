import SwiftUI

struct WatchModelTarget: Identifiable {
    let id = UUID()
    let provider: String
    let model: DSHModelInfo
}

struct ModelPickerView: View {
    let client: DSHClient
    let sessionId: String
    @Environment(\.dismiss) private var dismiss
    @State private var response: DSHModelsResponse?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var effortTarget: WatchModelTarget?
    @State private var selectingModel: String?

    private var currentSelection: DSHModelSelection? {
        response?.current?.lastUsed ?? response?.catalog?.defaultSelection
    }

    private func isCurrent(provider: String, model: DSHModelInfo) -> Bool {
        currentSelection?.provider == provider && currentSelection?.model == model.id
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("切换模型")
                    .font(.headline)
                if let current = currentSelection {
                    Text("当前：\(current.provider ?? "—") / \(current.model ?? "—")")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else if let groups = response?.catalog?.groups, !groups.isEmpty {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.name ?? group.id)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(group.models ?? []) { model in
                                Button {
                                    choose(group: group, model: model)
                                } label: {
                                    HStack(alignment: .top, spacing: 5) {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(model.name ?? model.id)
                                                .font(.caption)
                                                .multilineTextAlignment(.leading)
                                            if let efforts = model.reasoning?.efforts, !efforts.isEmpty {
                                                Text("支持思考强度：\(efforts.count) 档")
                                                    .font(.caption2)
                                                    .foregroundStyle(.tertiary)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                        if selectingModel == model.id {
                                            ProgressView().controlSize(.mini)
                                        } else if isCurrent(provider: group.id, model: model) {
                                            Image(systemName: "checkmark")
                                                .font(.caption2)
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    .padding(6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .disabled(selectingModel != nil)
                            }
                        }
                    }
                } else {
                    Text("没有可用的模型")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("关闭") { dismiss() }
                    .font(.caption)
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal, 4)
        }
        .task { await load() }
        .sheet(item: $effortTarget) { target in
            ModelEffortPicker(target: target, client: client, sessionId: sessionId) {
                dismiss()
            }
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            response = try await client.models(sessionId: sessionId)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func choose(group: DSHModelGroup, model: DSHModelInfo) {
        if let efforts = model.reasoning?.efforts, !efforts.isEmpty {
            effortTarget = WatchModelTarget(provider: group.id, model: model)
        } else {
            Task { await select(provider: group.id, model: model, effort: nil) }
        }
    }

    @MainActor
    private func select(provider: String, model: DSHModelInfo, effort: String?) async {
        selectingModel = model.id
        defer { selectingModel = nil }
        do {
            try await client.selectModel(sessionId: sessionId, provider: provider, model: model.id, reasoningEffort: effort)
            effortTarget = nil
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct ModelEffortPicker: View {
    let target: WatchModelTarget
    let client: DSHClient
    let sessionId: String
    let onSelected: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?

    private var efforts: [DSHModelEffort] { target.model.reasoning?.efforts ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(target.model.name ?? target.model.id)
                    .font(.headline)
                Text("选择思考强度")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let errorMessage { Text(errorMessage).font(.caption2).foregroundStyle(.red) }
                Button {
                    Task { await select(nil) }
                } label: {
                    Text("不指定强度")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                ForEach(efforts) { effort in
                    Button {
                        Task { await select(effort.id) }
                    } label: {
                        Text(effort.name ?? effort.id)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                }
                Button("取消") { dismiss() }
                    .buttonStyle(.plain)
                    .font(.caption)
            }
            .padding(.horizontal, 4)
        }
    }

    @MainActor
    private func select(_ effort: String?) async {
        do {
            try await client.selectModel(sessionId: sessionId, provider: target.provider, model: target.model.id, reasoningEffort: effort)
            dismiss()
            onSelected()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
