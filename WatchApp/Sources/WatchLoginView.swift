import SwiftUI

struct WatchLoginView: View {
    @EnvironmentObject private var app: WatchAppModel
    @State private var serverURLText = DSHAuthStore.loadServerURL().absoluteString
    @State private var password = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("DSH")
                    .font(.title2.bold())
                Text("在 iPhone 的 DSH App 中登录后，凭据会自动同步到手表。也可以在下方直接登录。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                TextField("服务器地址", text: $serverURLText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.footnote)
                    .padding(.vertical, 3)

                SecureField("访问密码", text: $password)
                    .font(.footnote)
                    .padding(.vertical, 3)

                Button {
                    Task { await app.directLogin(serverURLText: serverURLText, password: password) }
                } label: {
                    HStack {
                        if app.isLoggingIn { ProgressView() }
                        Text(app.isLoggingIn ? "登录中…" : "登录")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(app.isLoggingIn)

                if let error = app.loginError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }

                if !app.syncMessage.isEmpty {
                    Text(app.syncMessage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
        }
    }
}
