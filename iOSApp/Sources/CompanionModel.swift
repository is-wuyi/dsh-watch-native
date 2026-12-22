import Foundation
import SwiftUI

@MainActor
final class CompanionModel: ObservableObject {
    @Published var isBootstrapping = true
    @Published var isAuthenticated = false
    @Published var isBusy = false
    @Published var serverURLText: String
    @Published var password = ""
    @Published var errorMessage: String?
    @Published var home: DSHHome?
    @Published var syncState = DSHWatchSyncState()

    private var client: DSHClient?
    private var token: String?
    private let watchSync = DSHWatchSyncSession()
    private var didBootstrap = false

    init() {
        serverURLText = DSHAuthStore.loadServerURL().absoluteString
        watchSync.onStateChange = { [weak self] state in
            Task { @MainActor in self?.handleSyncState(state) }
        }
        watchSync.onIncomingCredentials = { [weak self] url, token in
            Task { @MainActor in self?.acceptIncomingCredentials(serverURL: url, token: token) }
        }
        watchSync.activate()
    }

    var sessionCount: Int {
        home?.workspaces.reduce(0) { $0 + $1.sessions.count } ?? 0
    }

    var recentSessions: [DSHSession] {
        let all = home?.workspaces.flatMap { $0.sessions } ?? []
        return all.sorted { $0.updatedAt > $1.updatedAt }
    }

    var syncSummary: String {
        if !syncState.isSupported { return "WatchConnectivity 不可用" }
        if !syncState.isActivated { return "正在激活 WatchConnectivity…" }
        #if os(iOS)
        if !syncState.isPaired { return "未配对 Apple Watch" }
        if !syncState.isWatchAppInstalled { return "手表上尚未安装 DSH" }
        #endif
        return syncState.isReachable ? "Apple Watch 可达" : "Apple Watch 已连接（后台可达）"
    }

    func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true
        let savedURL = DSHAuthStore.loadServerURL()
        serverURLText = savedURL.absoluteString
        if let savedToken = DSHAuthStore.loadToken() {
            token = savedToken
            client = DSHClient(baseURL: savedURL, token: savedToken)
            isAuthenticated = true
            syncToWatch()
            isBootstrapping = false
            await refreshHome()
        } else {
            isBootstrapping = false
        }
    }

    func login() async {
        guard !isBusy else { return }
        errorMessage = nil
        guard let serverURL = DSHConfig.normalizedServerURL(from: serverURLText) else {
            errorMessage = "请输入有效的服务器地址，例如 https://193.134.209.37:3082"
            return
        }
        guard !password.isEmpty else {
            errorMessage = "请输入访问密码"
            return
        }
        serverURLText = serverURL.absoluteString
        isBusy = true
        defer { isBusy = false }
        do {
            let info = try await DSHClient.login(serverURL: serverURL, password: password)
            DSHAuthStore.save(serverURL: serverURL, token: info.token, expiresAt: info.expiresAt)
            token = info.token
            client = DSHClient(baseURL: serverURL, token: info.token)
            password = ""
            isAuthenticated = true
            syncToWatch()
            await refreshHome()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshHome() async {
        guard let client else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            home = try await client.home()
            errorMessage = nil
        } catch DSHClientError.unauthorized {
            logout()
            errorMessage = "登录已失效，请重新登录"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func syncToWatch() {
        guard let token else { return }
        let serverURL = DSHAuthStore.loadServerURL()
        watchSync.sendCredentials(serverURL: serverURL, token: token)
    }

    func logout() {
        DSHAuthStore.clear()
        token = nil
        client = nil
        home = nil
        password = ""
        isAuthenticated = false
        errorMessage = nil
        watchSync.sendLoggedOut()
    }

    private func handleSyncState(_ state: DSHWatchSyncState) {
        syncState = state
    }

    private func acceptIncomingCredentials(serverURL: URL, token: String) {
        DSHAuthStore.save(serverURL: serverURL, token: token)
        self.token = token
        client = DSHClient(baseURL: serverURL, token: token)
        serverURLText = serverURL.absoluteString
        isAuthenticated = true
        Task { await refreshHome() }
    }
}
