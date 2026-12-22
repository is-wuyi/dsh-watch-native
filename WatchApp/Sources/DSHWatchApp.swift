import SwiftUI

@main
struct DSHWatchApp: App {
    @StateObject private var model = WatchAppModel()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(model)
        }
    }
}

struct WatchRootView: View {
    @EnvironmentObject private var app: WatchAppModel

    var body: some View {
        Group {
            switch app.phase {
            case .booting:
                VStack(spacing: 8) {
                    ProgressView()
                    Text("正在启动 DSH…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            case .signedOut:
                WatchLoginView()
            case .ready:
                NavigationStack(path: $app.path) {
                    WatchHomeView()
                        .navigationDestination(for: WatchRoute.self) { route in
                            if let client = app.client {
                                WatchChatView(route: route, client: client)
                            } else {
                                Text("连接已断开")
                            }
                        }
                }
            }
        }
        .task { await app.bootstrap() }
        .onChange(of: app.path) { _, newPath in
            if newPath.isEmpty, app.phase == .ready {
                Task { await app.loadHome() }
            }
        }
    }
}
