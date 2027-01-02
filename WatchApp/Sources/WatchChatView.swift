import SwiftUI
import PhotosUI
import WatchKit

struct WatchChatView: View {
    @StateObject private var store: ChatStore
    @EnvironmentObject private var app: WatchAppModel

    init(route: WatchRoute, client: DSHClient) {
        _store = StateObject(wrappedValue: ChatStore(client: client, sessionId: route.sessionId, title: route.title))
    }

    var body: some View {
        WatchChatSurface(store: store)
            .onAppear { app.attach(store) }
    }
}

/// A real navigation bar (including the system clock) floats over the same
/// scroll surface as the composer. Status never inserts a new layout row.
struct WatchChatSurface: View {
    @ObservedObject var store: ChatStore
    @EnvironmentObject private var app: WatchAppModel
    @State private var showWork = false
    @State private var forkSequence: Int?
    @State private var showNotices = false
    @State private var openAfterSheet: WatchRoute?
    @Environment(\.dismiss) private var dismiss
    @State private var showActions = false
    @State private var showRename = false
    @State private var showArchiveConfirm = false
    @State private var showPhotoPicker = false
    @State private var showTeams = false
    @State private var showVoiceInput = false
    @State private var showDraft = false
    @State private var showFinder = false
    @State private var showInbox = false
    @State private var delivery: WatchDelivery?
    @State private var readerMode = false
    @State private var follow = ChatFollowState()
    @State private var jump = 0
    @State private var photoItems: [PhotosPickerItem] = []

    var body: some View {
        GeometryReader { frame in
            let bottom = frame.size.width >= 190 ? CGFloat(6) : CGFloat(4)
            ChatTranscript(follow: $follow, update: store.scrollTick, jump: jump,
                           endClearance: readerMode ? 18 : bottom + 46) {
                messages
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) { ClockContrast() }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(readerMode ? 0.21 : 0.52)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: readerMode ? 14 : 48)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .overlay(alignment: .bottom) {
                controls
                    .padding(.horizontal, frame.size.width >= 190 ? 11 : 7)
                    .padding(.bottom, bottom)
            }
        }
        .ignoresSafeArea(.container, edges: .vertical)
        #if WATCH_LAYOUT_SAMPLE
        .task {
            let mode = ProcessInfo.processInfo.environment["SAMPLE_PAGE"]
            readerMode = mode == "focus"
            showVoiceInput = mode == "voice"
            if mode == "draft" { store.draft = "还有其他路线吗？" }
            if mode == "delivery" {
                await WatchLayoutProbe.checkDelivery()
                store.draft = "改成日出出发"
                try? await Task.sleep(for: .seconds(1.1))
                delivery = WatchDelivery(id: store.runRevision)
            }
            if mode == "snapshot" {
                let initial = store.events
                store.events = []
                try? await Task.sleep(for: .milliseconds(750))
                store.events = initial
                store.scrollTick += 1
            }
            if mode == "jump" || mode == "longJump" {
                try? await Task.sleep(for: .seconds(2.5))
                jump += 1
            } else if mode == "stream" || mode == "stay" {
                await WatchLayoutProbe.appendReply(to: store)
            }
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled && mode != "delivery" { WatchLayoutProbe.ready(mode) }
        }
        #endif
        .environmentObject(store)
        .navigationTitle("")
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showActions = true } label: {
                    Image(systemName: "ellipsis")
                        .overlay(alignment: .topTrailing) {
                            if let color = indicator {
                                Circle().fill(color).frame(width: 5, height: 5)
                                    .offset(x: 3, y: -5).allowsHitTesting(false)
                            }
                        }
                }
                .accessibilityLabel("会话菜单，\(status ?? store.title)")
            }
        }
        .confirmationDialog(store.title, isPresented: $showActions, titleVisibility: .visible) {
            if !store.interactions.isEmpty {
                Button("处理待办 (\(store.interactions.count))") { openInbox() }
            } else if let hint = store.remoteAttention {
                Button("\(hint.label) · 原设备") { explainRemote() }
            }
            if store.running {
                Button("停止生成", role: .destructive) { Task { await store.cancelResponse() } }
                    .disabled(store.stopping)
            }
            Button("任务与目标") { forkSequence = nil; showWork = true }
            Button("查找与引用") { showFinder = true }.disabled(store.sending)
            Button(app.notices.unreadCount > 0 ? "提醒（\(app.notices.unreadCount)）" : "提醒中心") { showNotices = true }
            if !showVoiceInput {
                Button(readerMode ? "显示输入栏" : "纯阅读") {
                    readerMode.toggle()
                    if follow.follows { jump += 1 }
                }
                Button("添加图片") { readerMode = false; showPhotoPicker = true }
                    .disabled(store.pendingImages.count >= 3 || store.sending)
                Button("语音输入") { readerMode = false; showVoiceInput = true }
                    .disabled(store.sending)
            }
            Button("智能体团队") { showTeams = true }
            Button("切换模型") { store.showModelPicker = true }
            Button("重命名") { showRename = true }
            Button("归档会话", role: .destructive) { showArchiveConfirm = true }
            Button("取消", role: .cancel) { }
        } message: {
            Text(store.errorMessage ?? status ?? "会话操作")
        }
        .sheet(item: $delivery) { choice in
            WatchDeliveryPicker { mode in
                delivery = nil
                submit(mode, choice: choice)
            }
            #if WATCH_LAYOUT_SAMPLE
            .task {
                WatchLayoutProbe.stage("picker-visible")
                await WatchLayoutProbe.settle("delivery")
            }
            #endif
        }
        .sheet(isPresented: $showWork, onDismiss: { forkSequence = nil; openSelectedRoute() }) {
            WatchWorkPanel(store: store, forkAt: forkSequence) { child in
                openAfterSheet = child
                showWork = false
            }
        }
        .sheet(isPresented: $showNotices, onDismiss: openSelectedRoute) {
            WatchNoticeCenter(notices: $app.notices) { id, title in
                openAfterSheet = WatchRoute(sessionId: id, title: title)
            }
        }
        .sheet(isPresented: $showFinder) {
            WatchMessageFinder(store: store) { text in appendDraft(text); showFinder = false }
        }
        .sheet(item: $store.selectedMessage, onDismiss: {
            if forkSequence != nil { showWork = true }
        }) { hit in
            NavigationStack {
                WatchMessageDetail(hit: hit, client: store.client, sessionID: store.sessionId) { text in
                    appendDraft(text)
                    store.selectedMessage = nil
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { store.selectedMessage = nil } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("关闭消息")
                    }
                    if let seq = hit.event.sessionSeq, seq > 0 {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                forkSequence = seq
                                store.selectedMessage = nil
                            } label: { Image(systemName: "arrow.triangle.branch") }
                            .accessibilityLabel("查看此处分支选项")
                        }
                    }
                }
            }
        }
        .confirmationDialog("选择待办", isPresented: $showInbox, titleVisibility: .visible) {
            ForEach(store.interactions) { task in
                Button(task.inboxTitle) { store.presentedInteraction = task }
            }
            Button("稍后", role: .cancel) { }
        }
        .sheet(isPresented: $showDraft) {
            WatchDraftEditor(store: store)
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItems,
                      maxSelectionCount: max(1, 3 - store.pendingImages.count), matching: .images)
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

    private func openSelectedRoute() {
        guard let route = openAfterSheet else { return }
        openAfterSheet = nil
        if route.sessionId == store.sessionId {
            if !store.interactions.isEmpty { openInbox() }
            else if store.remoteAttention != nil { explainRemote() }
        } else { app.show(route) }
    }

    private func appendDraft(_ text: String) {
        store.draft = DraftEdit.append(text, to: store.draft, quote: false)
        readerMode = false
    }

    private func openInbox() {
        if store.interactions.count > 1 { showInbox = true }
        else { store.presentedInteraction = store.interactions.first }
    }

    private func explainRemote() {
        store.alertMessage = "该请求已发往其他客户端，请在收到请求的设备上处理。手表可处理本页新收到的待办。"
    }

    private func submit(_ mode: DSHPromptMode, choice: WatchDelivery? = nil) {
        Task { if await store.send(mode: mode, choice: choice) { jump += 1 } }
    }

    private var status: String? {
        if !store.interactions.isEmpty { return store.interactions.contains(where: \.isApproval) ? "待审批" : "待回答" }
        if store.errorMessage != nil { return "连接异常" }
        if store.isConnecting { return "连接中" }
        if store.stopping { return "停止中" }
        if let hint = store.remoteAttention { return hint.label }
        guard store.running else { return nil }
        let phase = store.liveText.isEmpty ? "思考中" : "回复中"
        return store.queueCount > 0 ? "\(phase)·\(store.queueCount)" : phase
    }

    private var indicator: Color? {
        if !store.interactions.isEmpty || store.remoteAttention != nil { return .orange }
        if store.errorMessage != nil { return .red }
        if store.isConnecting || store.stopping { return .secondary }
        guard store.running else { return nil }
        return store.liveText.isEmpty ? .cyan : .mint
    }

    private var messages: some View {
        // Keep the final rows and live reply in the real layout. A fully lazy
        // stack can report zero distance while its last paragraph is offscreen.
        // Earlier pages stay lazy so scrolling a long thread does not load
        // every image or format every historical Markdown block at once.
        let rows = store.transcript
        let recent = rows.suffix(8)
        return VStack(alignment: .leading, spacing: 10) {
            if store.hasOlder {
                Button(store.isLoadingOlder ? "加载中…" : "加载更早的消息") {
                    Task { await store.loadOlder() }
                }
                .font(.caption2)
                .disabled(store.isLoadingOlder)
            }
            if rows.count > recent.count {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(rows.dropLast(recent.count)) { item in
                        WatchActivityRow(group: item)
                    }
                }
            }
            ForEach(recent) { item in
                WatchActivityRow(group: item)
            }
            WatchLiveMessageView()
            if store.transcript.isEmpty && store.liveText.isEmpty && store.liveReasoning.isEmpty {
                Text(store.errorMessage ?? status ?? "发送消息开始对话")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
            }
        }
        #if WATCH_LAYOUT_SAMPLE
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { y in
            WatchLayoutProbe.recordBottom(y)
        }
        #endif
    }

    @ViewBuilder private var controls: some View {
        if showVoiceInput {
            VoiceInputBar(client: store.client, onText: { store.draft += $0 },
                          onClose: { showVoiceInput = false })
        } else if readerMode {
            if !follow.follows {
                HStack { Spacer(minLength: 0); jumpButton }
            }
        } else {
            HStack(spacing: 0) {
                if !follow.follows {
                    jumpButton
                } else if !store.interactions.isEmpty {
                    ChatGlassIcon(symbol: "hand.raised.fill", label: "处理待办", tint: .orange.opacity(0.4),
                                  badge: store.interactions.count > 1 ? store.interactions.count : 0) { openInbox() }
                } else if store.remoteAttention != nil {
                    ChatGlassIcon(symbol: "info.circle", label: "原设备待办说明", tint: .orange.opacity(0.4)) { explainRemote() }
                } else {
                    ChatGlassIcon(symbol: "photo", label: store.pendingImages.isEmpty ? "添加图片" : "管理图片",
                                  badge: store.pendingImages.count) {
                        if store.pendingImages.isEmpty { showPhotoPicker = true } else { showDraft = true }
                    }
                    .disabled(store.sending)
                }
                compose.disabled(store.sending)
                if store.canSend || store.sending {
                    WatchSendKey(running: store.running, sending: store.sending) { mode in
                        let choice = WatchDelivery(id: store.runRevision)
                        if let mode { submit(mode, choice: store.running ? choice : nil) }
                        else { delivery = choice }
                    }
                } else {
                    ChatGlassIcon(symbol: "mic.fill", label: "语音输入") { showVoiceInput = true }
                }
            }
        }
    }

    private var jumpButton: some View {
        ChatGlassIcon(symbol: "arrow.down", label: "回到最新", tint: .blue.opacity(0.52)) {
            WKInterfaceDevice.current().play(.click)
            jump += 1
        }
    }

    @ViewBuilder private var compose: some View {
        if store.draft.isEmpty && store.pendingImages.isEmpty {
            // A native input link has a fully custom label and invokes the
            // system keyboard without another on-screen TextField bezel.
            TextFieldLink(prompt: Text("消息")) {
                if follow.follows {
                    HStack(spacing: 4) {
                        if let color = indicator { Circle().fill(color).frame(width: 5, height: 5) }
                        Text(status ?? "输入消息").lineLimit(1).minimumScaleFactor(0.76)
                    }
                    .font(.footnote).padding(.horizontal, 5)
                    .frame(maxWidth: .infinity).frame(height: 36).chatGlass()
                    .frame(height: 44).contentShape(Rectangle())
                } else {
                    Image(systemName: "square.and.pencil").font(.system(size: 15, weight: .semibold))
                        .frame(width: 36, height: 36).chatGlass()
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
            } onSubmit: { text in store.draft = text }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("输入消息")
        } else {
            Button { showDraft = true } label: {
                Text(store.draft.isEmpty ? "\(store.pendingImages.count) 张图" : store.draft)
                    .font(.footnote).lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, 7)
                    .frame(maxWidth: .infinity).frame(height: 36).chatGlass()
                    .frame(height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("编辑草稿或管理图片")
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
