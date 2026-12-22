import SwiftUI

@main
struct DSHCompanionApp: App {
    @StateObject private var model = CompanionModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: CompanionModel

    var body: some View {
        Group {
            if model.isBootstrapping {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在连接 DSH…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if model.isAuthenticated {
                ConnectedView()
            } else {
                LoginView()
            }
        }
        .task { await model.bootstrap() }
    }
}

struct LoginView: View {
    @EnvironmentObject private var model: CompanionModel
    @FocusState private var focusedField: Field?

    private enum Field { case server, password }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "applewatch")
                            .font(.system(size: 44, weight: .semibold))
                            .foregroundStyle(.tint)
                        Text("DSH on Apple Watch")
                            .font(.largeTitle.bold())
                        Text("先在 iPhone 上完成连接，登录凭据会自动同步到手表。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 28)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("服务器地址")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("https://193.134.209.37:3082", text: $model.serverURLText)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.URL)
                            .focused($focusedField, equals: .server)
                            .submitLabel(.next)
                            .onSubmit { focusedField = .password }
                            .padding(14)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("访问密码")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        SecureField("DSH 访问密码", text: $model.password)
                            .textContentType(.password)
                            .focused($focusedField, equals: .password)
                            .submitLabel(.go)
                            .onSubmit { Task { await model.login() } }
                            .padding(14)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    if let error = model.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Button {
                        Task { await model.login() }
                    } label: {
                        HStack {
                            if model.isBusy { ProgressView().tint(.white) }
                            Text(model.isBusy ? "正在登录…" : "登录")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.isBusy)

                    Text("凭据保存在本机 Keychain；Apple Watch 上的 DSH 会通过 WatchConnectivity 收到登录状态。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("DSH")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct ConnectedView: View {
    @EnvironmentObject private var model: CompanionModel
    @State private var showLogoutConfirm = false

    private var lastSyncedText: String {
        model.syncState.message.isEmpty ? "尚未同步" : model.syncState.message
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title2)
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("DSH 服务已连接")
                                .font(.headline)
                            Text(model.serverURLText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    LabeledContent("工作区", value: "\(model.home?.workspaces.count ?? 0)")
                    LabeledContent("会话", value: "\(model.sessionCount)")
                    Button {
                        Task { await model.refreshHome() }
                    } label: {
                        Label(model.isBusy ? "正在刷新…" : "刷新服务器数据", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(model.isBusy)
                } header: {
                    Text("服务器")
                } footer: {
                    if let error = model.errorMessage {
                        Text(error).foregroundStyle(.red)
                    }
                }

                Section {
                    LabeledContent("连接状态", value: model.syncSummary)
                    LabeledContent("同步状态", value: lastSyncedText)
                    Button {
                        model.syncToWatch()
                    } label: {
                        Label("重新同步到 Apple Watch", systemImage: "arrow.up.heart")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("使用方法")
                            .font(.footnote.weight(.semibold))
                        Text("登录后，在 Apple Watch 上打开 DSH。会话列表会直接连接同一台 DSH 服务；如果没有出现数据，请保持 iPhone 解锁并靠近手表后重试。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("Apple Watch")
                }

                if !model.recentSessions.isEmpty {
                    Section("最近会话") {
                        ForEach(model.recentSessions.prefix(6)) { session in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(session.running ? Color.green : Color.secondary.opacity(0.35))
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(session.effectiveTitle)
                                        .lineLimit(1)
                                    Text(DSHDateText.relative(session.updatedAt))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Section {
                    Button(role: .destructive) {
                        showLogoutConfirm = true
                    } label: {
                        Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    LabeledContent("版本", value: Bundle.main.appVersionText)
                }
            }
            .navigationTitle("DSH")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("退出登录？", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
                Button("退出手表与手机的登录状态", role: .destructive) { model.logout() }
                Button("取消", role: .cancel) { }
            } message: {
                Text("手表的凭据也会被清除，需要重新从 iPhone 登录同步。")
            }
        }
    }
}

extension Bundle {
    var appVersionText: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }
}

enum DSHDateText {
    static func relative(_ timestampMs: Double) -> String {
        guard timestampMs > 0 else { return "—" }
        let date = Date(timeIntervalSince1970: timestampMs / 1000)
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
