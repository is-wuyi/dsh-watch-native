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
    @Published var statuses: [String: DSHSessionStatus] = [:]
    @Published private(set) var homeRevision = 0
    @Published var message: String?
    @Published var loginError: String?
    @Published var isLoggingIn = false
    @Published var path: [WatchRoute] = [] {
        didSet {
            if mounted?.sessionId != path.last?.sessionId { detach() }
        }
    }
    @Published var notices = WatchNotices()
    private var mounted: ChatStore?

    @Published var showNewSession = false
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
        #if !WATCH_LAYOUT_SAMPLE
        sync.activate()
        #endif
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
        detach()
        notices.clear()
        home = nil
        statuses = [:]
        isLoadingHome = false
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
        defer { if client === self.client { isLoadingHome = false } }
        do {
            let next = try await client.home()
            guard client === self.client, !Task.isCancelled else { return }
            home = next
            statuses = [:]
            homeRevision += 1
            message = nil
        } catch is CancellationError {
            return
        } catch DSHClientError.unauthorized {
            guard client === self.client else { return }
            signOut()
            message = "登录已失效，请重新登录"
        } catch {
            if client === self.client { message = error.localizedDescription }
        }
    }

    /// The home view owns cancellation. At most two passive reads run concurrently;
    /// failed reads keep the normal session status instead of reporting a fake inbox.
    func checkActiveSessions() async {
        guard let client, let home else { return }
        let revision = homeRevision
        let ids = WatchDesk.candidates(home)
        var next: [String: DSHSessionStatus] = [:]
        for first in stride(from: 0, to: ids.count, by: 2) {
            guard !Task.isCancelled else { return }
            await withTaskGroup(of: (String, DSHSessionStatus?).self) { group in
                for id in ids[first...].prefix(2) {
                    group.addTask { (id, try? await client.status(sessionId: id)) }
                }
                for await (id, status) in group { next[id] = status }
            }
            guard !Task.isCancelled, client === self.client, homeRevision == revision else { return }
        }
        guard !Task.isCancelled, client === self.client, homeRevision == revision else { return }
        statuses = next
        notices.refresh(home: home, states: next)
    }

    func createSession(in workspace: DSHWorkspace?) async -> WatchRoute? {
        guard let client else { return nil }
        do {
            let response = try await client.createSession(workspaceId: workspace?.id)
            guard client === self.client else { return nil }
            guard let sessionId = response.sessionId, !sessionId.isEmpty else {
                message = "新会话创建失败"
                return nil
            }
            await loadHome()
            guard client === self.client else { return nil }
            let route = WatchRoute(sessionId: sessionId, title: "新会话")
            path.append(route)
            return route
        } catch DSHClientError.unauthorized {
            guard client === self.client else { return nil }
            signOut()
            message = "登录已失效，请重新登录"
        } catch {
            guard client === self.client else { return nil }
            message = error.localizedDescription
        }
        return nil
    }

    /// Bind the subscription to the navigation route, not transient sheets.
    /// Leaving this route releases pending requests. A wrist drop does not.
    func attach(_ store: ChatStore) {
        guard client === store.client, mounted !== store else { return }
        detach()
        notices.markRead(sessionID: store.sessionId)
        mounted = store
        store.receiveEvents = { [weak self, weak store] events in
            guard let self, let store, self.mounted === store else { return }
            for event in events where !event.type.hasPrefix("live-") && !event.type.hasPrefix("tool/") {
                self.notices.received(sessionID: store.sessionId, title: store.title, event: event)
            }
        }
        store.start()
    }

    private func detach() {
        guard let store = mounted else { return }
        store.receiveEvents = nil
        store.stopPolling()
        notices.disconnected(sessionID: store.sessionId)
        mounted = nil
    }

    func show(_ route: WatchRoute) {
        if let existing = path.firstIndex(where: { $0.sessionId == route.sessionId }) {
            path = Array(path.prefix(through: existing))
        } else { path.append(route) }
    }

    func open(_ session: DSHSession) {
        path.append(WatchRoute(sessionId: session.id, title: session.effectiveTitle))
    }

    func signOut() {
        DSHAuthStore.clear()
        token = nil
        serverURL = nil
        detach()
        notices.clear()
        client = nil
        statuses = [:]
        isLoadingHome = false
        home = nil
        path = []
        phase = .signedOut
        message = nil
    }
}
