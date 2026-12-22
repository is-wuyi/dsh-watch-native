import Foundation
import SwiftUI

struct WatchRoute: Hashable {
    let sessionId: String
    let title: String
}

@MainActor
final class WatchAppModel: ObservableObject {
    enum Phase: Equatable { case booting, signedOut, ready }

    @Published var phase: Phase = .booting
    @Published var home: DSHHome?
    @Published var isLoadingHome = false
    @Published var message: String?
    @Published var loginError: String?
    @Published var isLoggingIn = false
    @Published var path: [WatchRoute] = []
    @Published var showNewSession = false
    @Published var showSettings = false
    @Published var syncMessage = ""

    private(set) var client: DSHClient?
    private(set) var token: String?
    private var serverURL: URL?
    private let sync = DSHWatchSyncSession()
    private var didBootstrap = false

    init() {
        sync.onStateChange = { [weak self] state in
            Task { @MainActor in self?.syncMessage = state.message }
        }
        sync.onIncomingCredentials = { [weak self] serverURL, token in
            Task { @MainActor in self?.applyCredentials(serverURL: serverURL, token: token) }
        }
        sync.onLoggedOut = { [weak self] in
            Task { @MainActor in self?.signOut() }
        }
        sync.activate()
    }

    var workspaces: [DSHWorkspace] { home?.workspaces ?? [] }

    func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true
        if let savedToken = DSHAuthStore.loadToken() {
            applyCredentials(serverURL: DSHAuthStore.loadServerURL(), token: savedToken)
        } else {
            phase = .signedOut
        }
    }

    func directLogin(serverURLText: String, password: String) async {
        guard !isLoggingIn else { return }
        loginError = nil
        guard let serverURL = DSHConfig.normalizedServerURL(from: serverURLText) else {
            loginError = "服务器地址无效"
            return
        }
        guard !password.isEmpty else {
            loginError = "密码不能为空"
            return
        }
        isLoggingIn = true
        defer { isLoggingIn = false }
        do {
            let info = try await DSHClient.login(serverURL: serverURL, password: password)
            DSHAuthStore.save(serverURL: serverURL, token: info.token, expiresAt: info.expiresAt)
            applyCredentials(serverURL: serverURL, token: info.token)
            sync.sendCredentials(serverURL: serverURL, token: info.token)
        } catch {
            loginError = error.localizedDescription
        }
    }

    func applyCredentials(serverURL: URL, token: String) {
        guard let normalized = DSHConfig.normalizedServerURL(from: serverURL.absoluteString) else { return }
        if self.serverURL == normalized && self.token == token && phase == .ready {
            return
        }
        DSHAuthStore.save(serverURL: normalized, token: token)
        self.serverURL = normalized
        self.token = token
        self.client = DSHClient(baseURL: normalized, token: token)
        self.phase = .ready
        self.path = []
        self.loginError = nil
        self.message = nil
        Task { await loadHome() }
    }

    func loadHome() async {
        guard let client, !isLoadingHome else { return }
        isLoadingHome = true
        defer { isLoadingHome = false }
        do {
            home = try await client.home()
            message = nil
        } catch DSHClientError.unauthorized {
            signOut()
            message = "登录已失效，请重新登录"
        } catch {
            message = error.localizedDescription
        }
    }

    func createSession(in workspace: DSHWorkspace?) async -> WatchRoute? {
        guard let client else { return nil }
        do {
            let response = try await client.createSession(workspaceId: workspace?.id)
            guard let sessionId = response.sessionId, !sessionId.isEmpty else {
                message = "新会话创建失败"
                return nil
            }
            await loadHome()
            let route = WatchRoute(sessionId: sessionId, title: "新会话")
            path.append(route)
            return route
        } catch DSHClientError.unauthorized {
            signOut()
            message = "登录已失效，请重新登录"
        } catch {
            message = error.localizedDescription
        }
        return nil
    }

    func open(_ session: DSHSession) {
        path.append(WatchRoute(sessionId: session.id, title: session.effectiveTitle))
    }

    func signOut() {
        DSHAuthStore.clear()
        token = nil
        serverURL = nil
        client = nil
        home = nil
        path = []
        phase = .signedOut
        message = nil
    }
}
