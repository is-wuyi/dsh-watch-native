import SwiftUI
import Foundation

struct WatchMarkdownBlocksView: View {
    let text: String
    private let blocks: [WatchMarkdownBlock]

    init(text: String) {
        self.text = text
        self.blocks = WatchMarkdownParser.parse(text)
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
            Text(verbatim: content)
                .font(.system(size: 10, design: .monospaced))
                .lineSpacing(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func table(header: [String], rows: [[String]]) -> some View {
        let columnCount = max(header.count, rows.map(\.count).max() ?? 0)
        return VStack(alignment: .leading, spacing: 4) {
            if rows.isEmpty {
                rowCard(header, header: [], columnCount: columnCount)
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, cells in
                    rowCard(cells, header: header, columnCount: columnCount)
                }
            }
        }
    }

    private func rowCard(_ cells: [String], header: [String], columnCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(0..<columnCount, id: \.self) { index in
                let value = index < cells.count ? cells[index] : ""
                if !value.isEmpty {
                    HStack(alignment: .top, spacing: 5) {
                        if index < header.count, !header[index].isEmpty {
                            Text(WatchMarkdownInline.make(header[index]))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        Text(WatchMarkdownInline.make(value))
                            .font(.caption2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
