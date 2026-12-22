import Foundation
import WatchConnectivity

struct DSHWatchSyncState {
    var isSupported = WCSession.isSupported()
    var isActivated = false
    var isPaired = false
    var isWatchAppInstalled = false
    var isReachable = false
    var message = ""
}

final class DSHWatchSyncSession: NSObject, WCSessionDelegate {
    var onStateChange: ((DSHWatchSyncState) -> Void)?
    var onIncomingCredentials: ((URL, String) -> Void)?
    var onLoggedOut: (() -> Void)?

    private var pendingCredentials: (serverURL: URL, token: String)?
    private var pendingLogout = false
    private var lastMessage = ""

    func activate() {
        guard WCSession.isSupported() else {
            publish("此设备不支持 WatchConnectivity")
            return
        }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        publish("正在激活与 Apple Watch 的连接…")
    }

    func sendCredentials(serverURL: URL, token: String) {
        pendingCredentials = (serverURL, token)
        pendingLogout = false
        attemptSend()
    }

    func sendLoggedOut() {
        pendingCredentials = nil
        pendingLogout = true
        attemptSend()
    }

    private func attemptSend() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }

        #if os(iOS)
        guard session.isPaired else {
            publish("还没有配对的 Apple Watch")
            return
        }
        guard session.isWatchAppInstalled else {
            publish("手表上还未安装 DSH，请先用 WatchBridge 安装")
            return
        }
        #endif

        if pendingLogout {
            do {
                try session.updateApplicationContext(["loggedOut": true])
                pendingLogout = false
                publish("已通知手表退出登录")
            } catch {
                publish("清理手表登录状态失败：\(error.localizedDescription)")
            }
            return
        }

        guard let pending = pendingCredentials else { return }
        do {
            try session.updateApplicationContext([
                "serverURL": pending.serverURL.absoluteString,
                "token": pending.token,
                "updatedAt": Date().timeIntervalSince1970
            ])
            pendingCredentials = nil
            publish("登录凭据已发送到 Apple Watch")
        } catch {
            publish("发送到手表失败：\(error.localizedDescription)")
        }
    }

    private func publish(_ message: String) {
        lastMessage = message
        var state = DSHWatchSyncState()
        state.isSupported = WCSession.isSupported()
        if WCSession.isSupported() {
            let session = WCSession.default
            state.isActivated = session.activationState == .activated
            state.isReachable = session.isReachable
            #if os(iOS)
            state.isPaired = session.isPaired
            state.isWatchAppInstalled = session.isWatchAppInstalled
            #endif
        }
        state.message = message
        DispatchQueue.main.async { self.onStateChange?(state) }
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if let error {
            publish("WatchConnectivity 激活失败：\(error.localizedDescription)")
        } else {
            publish("Apple Watch 连接已激活")
        }
        let context = session.receivedApplicationContext
        if context["loggedOut"] as? Bool == true {
            DispatchQueue.main.async { self.onLoggedOut?() }
        } else if let rawURL = context["serverURL"] as? String,
           let url = DSHConfig.normalizedServerURL(from: rawURL),
           let token = context["token"] as? String,
           !token.isEmpty {
            DispatchQueue.main.async { self.onIncomingCredentials?(url, token) }
        }
        attemptSend()
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) { }

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
    #endif

    #if os(iOS)
    func sessionWatchStateDidChange(_ session: WCSession) {
        publish("手表状态已更新")
        attemptSend()
    }
    #endif

    func sessionReachabilityDidChange(_ session: WCSession) {
        publish(session.isReachable ? "Apple Watch 可达" : "Apple Watch 暂不可达")
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if applicationContext["loggedOut"] as? Bool == true {
            DispatchQueue.main.async { self.onLoggedOut?() }
            return
        }
        guard let rawURL = applicationContext["serverURL"] as? String,
              let url = DSHConfig.normalizedServerURL(from: rawURL),
              let token = applicationContext["token"] as? String,
              !token.isEmpty else { return }
        DispatchQueue.main.async { self.onIncomingCredentials?(url, token) }
    }
}
