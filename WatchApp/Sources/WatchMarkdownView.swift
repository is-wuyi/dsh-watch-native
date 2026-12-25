import SwiftUI
import Foundation

struct WatchMarkdownBlocksView: View {
    let text: String

    private var blocks: [WatchMarkdownBlock] {
        WatchMarkdownParser.parse(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                WatchMarkdownBlockView(block: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WatchMarkdownBlockView: View {
    let block: WatchMarkdownBlock

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(WatchMarkdownInline.make(text))
                .font(headingFont(level))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        case .paragraph(let text):
            Text(WatchMarkdownInline.make(text))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        case .code(let language, let content):
            codeView(language: language, content: content)
        case .quote(let text):
            Text(WatchMarkdownInline.make(text))
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color.secondary.opacity(0.35)).frame(width: 2)
                }
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .listItem(let marker, let text, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(marker)
                    .foregroundStyle(.secondary)
                Text(WatchMarkdownInline.make(text))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(min(indent / 2, 3)) * 8)
        case .table(let header, let rows):
            table(header: header, rows: rows)
        case .divider:
            Rectangle()
                .fill(Color.secondary.opacity(0.25))
                .frame(height: 1)
                .padding(.vertical, 2)
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .headline
        case 2: return .subheadline.bold()
        default: return .footnote.bold()
        }
    }

    private func codeView(language: String?, content: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let language, !language.isEmpty {
                Text(language)
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: content)
                    .font(.system(size: 10, design: .monospaced))
                    .fixedSize(horizontal: true, vertical: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func table(header: [String], rows: [[String]]) -> some View {
        let allRows: [[String]] = header.isEmpty ? rows : [header] + rows
        return ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(allRows.enumerated()), id: \.offset) { rowIndex, cells in
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                            Text(WatchMarkdownInline.make(cell))
                                .font(.caption2)
                                .fontWeight(rowIndex == 0 && !header.isEmpty ? .semibold : .regular)
                                .frame(width: 70, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 6)
                    .background(rowIndex == 0 && !header.isEmpty ? Color.white.opacity(0.08) : Color.clear)
                    if rowIndex < allRows.count - 1 {
                        Rectangle()
                            .fill(Color.secondary.opacity(0.2))
                            .frame(height: 1)
                    }
                }
            }
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

enum WatchMarkdownInline {
    static func make(_ text: String) -> AttributedString {
        if let attributed = try? AttributedString(markdown: text, options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return attributed
        }
        return AttributedString(text)
    }
}
