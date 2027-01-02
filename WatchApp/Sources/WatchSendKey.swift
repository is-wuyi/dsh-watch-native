import SwiftUI

struct WatchSendOptions: View {
    @AppStorage(WatchSendPreference.key) private var preference = WatchSendPreference.choose

    var body: some View {
        List {
            Section {
                ForEach(WatchSendPreference.allCases) { value in
                    Button { preference = value } label: {
                        HStack {
                            Text(value.title).font(.footnote)
                            Spacer()
                            if value == preference { Image(systemName: "checkmark").foregroundStyle(.mint) }
                        }
                    }
                    .accessibilityValue(value == preference ? "已选择" : "")
                }
            } footer: {
                Text("只影响任务运行时。引导会打断本轮；长按发送键可临时改选。")
                    .font(.caption2)
            }
        }
        .navigationTitle("运行中发送")
    }
}

/// One exclusive gesture prevents a long press from also firing the default.
struct WatchSendKey: View {
    let running: Bool
    let sending: Bool
    let select: (DSHPromptMode?) -> Void
    @AppStorage(WatchSendPreference.key) private var preference = WatchSendPreference.choose

    private var icon: String {
        if sending { return "hourglass" }
        if !running || preference == .choose { return "arrow.up" }
        return preference == .steer ? "bolt.fill" : "text.append"
    }

    private var label: String {
        if !running { return "发送" }
        switch preference {
        case .choose: return "选择发送方式"
        case .queue: return "排队发送"
        case .steer: return "立即引导，打断当前回复"
        }
    }

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 36, height: 36)
            .chatGlass(tint: running && preference == .steer ? .orange.opacity(0.68) : .blue.opacity(0.65))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .gesture(LongPressGesture(minimumDuration: 0.45).exclusively(before: TapGesture()).onEnded { event in
                switch event {
                case .first: deliver(longPress: true)
                case .second: deliver(longPress: false)
                }
            })
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(label)
            .accessibilityAction { deliver(longPress: false) }
            .accessibilityAction(named: Text("选择发送方式")) { deliver(longPress: true) }
            .disabled(sending)
    }

    private func deliver(longPress: Bool) {
        guard !sending, !longPress || running else { return }
        select(preference.delivery(running: running, longPress: longPress))
    }
}
