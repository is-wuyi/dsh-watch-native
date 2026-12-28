import SwiftUI
import PhotosUI
import UIKit

/// Keep previews and removal controls out of the transcript while composing.
struct WatchDraftEditor: View {
    @ObservedObject var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var items: [PhotosPickerItem] = []

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                TextField("消息", text: $store.draft)
                ForEach(store.pendingImages) { image in
                    HStack {
                        if let thumbnail = UIImage(data: image.data) {
                            Image(uiImage: thumbnail).resizable().scaledToFit().frame(height: 58)
                        }
                        Spacer()
                        Button(role: .destructive) { store.removePendingImage(image.id) } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain).accessibilityLabel("移除图片")
                    }
                }
                if store.pendingImages.count < 3 {
                    PhotosPicker(selection: $items, maxSelectionCount: 3 - store.pendingImages.count, matching: .images) {
                        Label("添加图片", systemImage: "photo")
                    }
                }
                Button("完成") { dismiss() }
            }
        }
        .onChange(of: items) { _, photos in
            guard !photos.isEmpty else { return }
            Task {
                for photo in photos {
                    if let data = try? await photo.loadTransferable(type: Data.self) {
                        store.addPendingImageData(data)
                    }
                }
                items = []
            }
        }
    }
}
