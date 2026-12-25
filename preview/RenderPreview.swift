import SwiftUI
import AppKit
import Foundation

@main
struct RenderPreview {
    @MainActor
    static func main() {
        let outputPath = CommandLine.arguments.dropFirst().first ?? "preview-output"
        let outputURL = URL(fileURLWithPath: outputPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)

        let markdown = [
            "# 会话摘要",
            "",
            "这是普通段落，包含 **加粗**、*斜体*、`行内代码` 和 [DSH 文档](https://github.com)。",
            "",
            "## 待办事项",
            "- [x] 安装手表 App",
            "- [ ] 测试 Markdown 渲染",
            "- 普通列表项",
            "",
            "1. 第一步",
            "2. 第二步",
            "",
            "> 引用一段说明文字。",
            "",
            "```swift",
            "let greeting = \"Hello, Watch\"",
            "print(greeting)",
            "```",
            "",
            "| 功能 | 状态 |",
            "| --- | --- |",
            "| 语音 | 已适配 |",
            "| 团队 | 已适配 |",
            "",
            "---",
            "",
            "最后一段：查看完整内容与普通文本混排。"
        ].joined(separator: "\n")

        let reasoning = [
            "## 思维链摘要",
            "",
            "让我先检查配置，并验证可用的模型。",
            "",
            "1. 确认桥接是否连通",
            "2. 确认翻译模型返回",
            "",
            "- 当前翻译模型：`hk/sensenova-6.8-flash-lite`",
            "- 目标语言：自动"
        ].joined(separator: "\n")

        render(name: "markdown-message", title: "DSH · 消息 Markdown", text: markdown, font: .footnote, foreground: .primary, to: outputURL)
        render(name: "markdown-reasoning", title: "思考过程翻译", text: reasoning, font: .caption2, foreground: .secondary, to: outputURL)
        render(name: "markdown-table", title: "表格 · 多列", text: "| 模块 | 能力 | 状态 |\n| --- | --- | --- |\n| 语音 | 本地录音 + Host 识别 | 已适配 |\n| 团队 | 成员、任务、消息 | 已适配 |\n| 翻译 | CoT 摘要与切换 | 已适配 |", font: .footnote, foreground: .primary, to: outputURL)
        print("Rendered previews to \(outputURL.path)")
    }

    @MainActor
    private static func render(name: String, title: String, text: String, font: Font, foreground: Color, to directory: URL) {
        let view = VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            WatchMarkdownBlocksView(text: text)
                .font(font)
                .foregroundStyle(foreground)
        }
        .padding(10)
        .frame(width: 198, alignment: .topLeading)
        .background(Color(red: 0.06, green: 0.06, blue: 0.07))
        .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(width: 198, height: nil)
        var saved = false
        if let nsImage = renderer.nsImage {
            saved = save(nsImage, to: directory.appendingPathComponent(name + ".png"))
        }
        if !saved, let cgImage = renderer.cgImage {
            let rep = NSBitmapImageRep(cgImage: cgImage)
            if let data = rep.representation(using: NSBitmapImageRep.FileType.png, properties: [:]) {
                try? data.write(to: directory.appendingPathComponent(name + ".png"))
                saved = true
            }
        }
        print("\(name): \(saved ? "saved" : "failed")")
    }

    @MainActor
    private static func save(_ image: NSImage, to url: URL) -> Bool {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try data.write(to: url)
            return true
        } catch {
            print("write failed \(url.lastPathComponent): \(error.localizedDescription)")
            return false
        }
    }
}
