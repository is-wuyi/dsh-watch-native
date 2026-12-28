import SwiftUI

/// One material per control, never a background on the full-width dock.
extension View {
    @ViewBuilder
    func chatGlass(tint: Color? = nil, interactive: Bool = true) -> some View {
        #if compiler(>=6.2)
        if #available(watchOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(interactive), in: Capsule())
        } else { chatMaterial(tint: tint) }
        #else
        chatMaterial(tint: tint)
        #endif
    }

    private func chatMaterial(tint: Color?) -> some View {
        background(tint ?? Color.clear, in: Capsule())
            .background(.thinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
    }
}

/// Keep the visual diameter modest without shrinking the tappable target.
struct ChatGlassIcon: View {
    let symbol: String
    let label: String
    var tint: Color? = nil
    var badge: Int = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 36, height: 36)
                .chatGlass(tint: tint)
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text("\(badge)").font(.system(size: 10, weight: .bold))
                            .frame(minWidth: 15, minHeight: 15)
                            .background(.blue, in: Capsule())
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
