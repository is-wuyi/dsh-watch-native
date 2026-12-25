import SwiftUI
import PhotosUI
import UIKit

struct WatchChatView: View {
    @StateObject private var store: ChatStore
    @EnvironmentObject private var app: WatchAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showActions = false
    @State private var showRename = false
    @State private var showArchiveConfirm = false
    @State private var showPhotoPicker = false
    @State private var showTeams = false
    @State private var showVoiceInput = false
    @State private var isFollowingMessages = true
    @State private var bottomAnchorY: CGFloat = .greatestFiniteMagnitude
    @State private var scrollViewportHeight: CGFloat = 0
    @FocusState private var composerFocused: Bool
    @State private var photoItems: [PhotosPickerItem] = []

    init(route: WatchRoute, client: DSHClient) {
        _store = StateObject(wrappedValue: ChatStore(client: client, sessionId: route.sessionId, title: route.title))
    }

    var body: some View {
        VStack(spacing: 0) {
            statusArea
            messages
        }
        .safeAreaInset(edge: .bottom) { composer }
        .environmentObject(store)
        .navigationTitle(store.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showActions = true
                } label: {
                    Image(systemName: "ellipsis")
                }
            }
        }
        .confirmationDialog("会话操作", isPresented: $showActions, titleVisibility: .hidden) {
            Button("智能体团队") { showTeams = true }
            Button("重命名") { showRename = true }
            Button("切换模型") { store.showModelPicker = true }
            Button("归档会话", role: .destructive) { showArchiveConfirm = true }
            Button("取消", role: .cancel) { }
        }
        .task { store.start() }
        .onDisappear { store.stopPolling() }
        .onChange(of: photoItems) { _, items in
            Task { await loadPhotos(items) }
        }
        .sheet(item: $store.presentedInteraction) { interaction in
            InteractionSheet(interaction: interaction)
                .environmentObject(store)
        }
        .sheet(isPresented: $store.showModelPicker) {
            ModelPickerView(client: store.client, sessionId: store.sessionId)
        }
        .sheet(isPresented: $showRename) {
            WatchRenameView(initialTitle: store.title) { newTitle in
                await store.rename(to: newTitle)
            }
        }
        .sheet(isPresented: $showTeams) {
            AgentTeamsView(client: store.client)
        }
        .confirmationDialog("归档这个会话？", isPresented: $showArchiveConfirm, titleVisibility: .visible) {
            Button("归档", role: .destructive) {
                Task {
                    if await store.archiveSession() { dismiss() }
                }
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("归档后会话会从首页列表中移除。")
        }
        .alert("提示", isPresented: Binding(get: { store.alertMessage != nil }, set: { if !$0 { store.alertMessage = nil } })) {
            Button("好", role: .cancel) { }
        } message: {
            Text(store.alertMessage ?? "")
        }
    }

    private var runningStatusText: String {
        let base = (store.liveText.isEmpty && store.liveReasoning.isEmpty) ? "思考中" : "回复中"
        return store.queueCount > 0 ? "\(base) · 队列 \(store.queueCount)" : base
    }

    @ViewBuilder
    private var statusArea: some View {
        if store.isConnecting && store.events.isEmpty {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("正在连接会话…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
        } else if store.running || !store.interactions.isEmpty || store.errorMessage != nil {
            VStack(spacing: 4) {
                if let error = store.errorMessage {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if store.running {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.55)
                        Text(runningStatusText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Button {
                            Task { await store.cancelResponse() }
                        } label: {
                            Image(systemName: store.stopping ? "hourglass" : "stop.fill")
                                .font(.system(size: 9, weight: .bold))
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(Color.white.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.white)
                        .disabled(store.stopping)
                        .accessibilityLabel("停止生成")
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                }
                if !store.interactions.isEmpty {
                    Button {
                        store.presentedInteraction = store.interactions.first
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "hand.raised.fill")
                            Text(store.interactions.contains(where: \.isApproval) ? "有操作需要审批" : "有问题需要回答")
                            Spacer(minLength: 0)
                            Text("\(store.interactions.count)")
                                .font(.caption2)
                        }
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.22), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
        }
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if store.hasOlder {
                            Button {
                                Task { await store.loadOlder() }
                            } label: {
                                HStack(spacing: 4) {
                                    if store.isLoadingOlder { ProgressView().controlSize(.mini) }
                                    Text(store.isLoadingOlder ? "加载中…" : "加载更早的消息")
                                }
                                .font(.caption2)
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(store.isLoadingOlder)
                        }
                        ForEach(Array(store.events.enumerated()), id: \.offset) { _, event in
                            WatchChatEventRow(event: event)
                        }
                        WatchLiveMessageView()
                        Color.clear
                            .frame(height: 1)
                            .id("bottom")
                            .background(
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: ChatBottomAnchorPreferenceKey.self,
                                        value: geo.frame(in: .named("chatScroll")).maxY
                                    )
                                }
                            )
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
                .coordinateSpace(name: "chatScroll")
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: ChatViewportHeightPreferenceKey.self,
                            value: geo.size.height
                        )
                    }
                )
                .chatScrollFollowTracking(isFollowing: $isFollowingMessages)
                .onPreferenceChange(ChatBottomAnchorPreferenceKey.self) { value in
                    bottomAnchorY = value
                    if value < .greatestFiniteMagnitude,
                       scrollViewportHeight > 0,
                       value <= scrollViewportHeight + 28 {
                        isFollowingMessages = true
                    }
                }
                .onPreferenceChange(ChatViewportHeightPreferenceKey.self) { value in
                    scrollViewportHeight = value
                    if bottomAnchorY < .greatestFiniteMagnitude,
                       value > 0,
                       bottomAnchorY <= value + 28 {
                        isFollowingMessages = true
                    }
                }
                .onChange(of: store.scrollTick) { _, _ in
                    guard isFollowingMessages else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo("bottom", anchor: .bottom)
                    }
                }
                .onAppear {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }

                if !isFollowingMessages {
                    Button {
                        isFollowingMessages = true
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 26, height: 26)
                            .background(Color.black.opacity(0.68), in: Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .padding(.bottom, 3)
                    .transition(.opacity)
                    .accessibilityLabel("回到底部")
                }
            }
        }
    }

    private var composer: some View {
        VStack(spacing: 5) {
            if showVoiceInput {
                VoiceInputBar(
                    client: store.client,
                    onText: { text in
                        if store.draft.isEmpty {
                            store.draft = text
                        } else {
                            store.draft += text
                        }
                        showVoiceInput = false
                    },
                    onClose: {
                        showVoiceInput = false
                    }
                )
            } else {
                standardComposerBody
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial)
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItems, maxSelectionCount: 3, matching: .images)
    }

    @ViewBuilder
    private var standardComposerBody: some View {
        if !store.pendingImages.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(store.pendingImages) { pending in
                        ZStack(alignment: .topTrailing) {
                            if let image = UIImage(data: pending.data) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 42, height: 42)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            Button {
                                store.removePendingImage(pending.id)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black)
                            }
                            .buttonStyle(.plain)
                            .offset(x: 4, y: -4)
                        }
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        HStack(alignment: .center, spacing: 4) {
            Button {
                showPhotoPicker = true
            } label: {
                Image(systemName: "photo")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.09), in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("添加图片")

            ZStack(alignment: .trailing) {
                // watchOS 26 draws an intrinsic gray capsule behind SwiftUI TextField,
                // and .textFieldStyle(.plain) no longer removes it. Keep the real
                // TextField as an invisible input layer and paint our own compact capsule.
                TextField("", text: $store.draft)
                    .textFieldStyle(.plain)
                    .font(.footnote)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($composerFocused)
                    .opacity(0.001)
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)

                HStack(spacing: 0) {
                    Text(store.draft.isEmpty ? "输入消息…" : store.draft)
                        .font(.footnote)
                        .foregroundStyle(store.draft.isEmpty ? Color.secondary : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 10)
                .padding(.trailing, 32)
                .frame(height: 32)
                .frame(maxWidth: .infinity)
                .background(Color.white.opacity(0.09), in: Capsule())
                .contentShape(Capsule())
                .onTapGesture { composerFocused = true }

                Button {
                    composerFocused = false
                    showVoiceInput = true
                } label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.trailing, 3)
                .accessibilityLabel("语音输入")
            }
            .frame(maxWidth: .infinity)
            .layoutPriority(1)

            Button {
                composerFocused = false
                isFollowingMessages = true
                Task { await store.send() }
            } label: {
                Group {
                    if store.sending {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.footnote.weight(.bold))
                    }
                }
                .frame(width: 32, height: 32)
                .foregroundStyle(store.canSend && !store.sending ? Color.white : Color.secondary)
                .background(
                    Circle().fill(store.canSend && !store.sending ? Color.accentColor : Color.white.opacity(0.12))
                )
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!store.canSend || store.sending)
        }
    }

    @MainActor
    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) {
                store.addPendingImageData(data)
            }
        }
        photoItems = []
    }
}

struct WatchRenameView: View {
    let onSave: (String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var saving = false

    init(initialTitle: String, onSave: @escaping (String) async -> Bool) {
        self.onSave = onSave
        _title = State(initialValue: initialTitle)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("重命名会话")
                    .font(.headline)
                TextField("会话标题", text: $title)
                    .font(.footnote)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack {
                    Button("取消") { dismiss() }
                    Spacer()
                    Button {
                        Task {
                            saving = true
                            let ok = await onSave(title)
                            saving = false
                            if ok { dismiss() }
                        }
                    } label: {
                        if saving { ProgressView().controlSize(.mini) } else { Text("保存") }
                    }
                    .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(.horizontal, 4)
        }
    }
}
