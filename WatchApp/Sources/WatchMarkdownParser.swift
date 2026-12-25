import Foundation

enum WatchMarkdownBlock {
    case heading(level: Int, text: String)
    case paragraph(String)
    case code(language: String?, content: String)
    case quote(String)
    case listItem(marker: String, text: String, indent: Int)
    case table(header: [String], rows: [[String]])
    case divider
}

enum WatchMarkdownParser {
    static func parse(_ source: String) -> [WatchMarkdownBlock] {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [WatchMarkdownBlock] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { index += 1; continue }

            if let fence = fenceMarker(trimmed) {
                let language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                index += 1
                var codeLines: [String] = []
                while index < lines.count {
                    let codeTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
                    if isClosingFence(codeTrimmed, fence: fence) {
                        index += 1
                        break
                    }
                    codeLines.append(lines[index])
                    index += 1
                }
                blocks.append(.code(language: language.isEmpty ? nil : language, content: codeLines.joined(separator: "\n")))
                continue
            }

            if let heading = parseHeading(trimmed) {
                blocks.append(.heading(level: heading.level, text: heading.text))
                index += 1
                continue
            }

            if isHorizontalRule(trimmed) {
                blocks.append(.divider)
                index += 1
                continue
            }

            if trimmed.contains("|"), index + 1 < lines.count, isTableSeparator(lines[index + 1]), let header = splitTableRow(line) {
                let separatorCells = splitTableRow(lines[index + 1]) ?? []
                let columnCount = max(header.count, separatorCells.count)
                index += 2
                var rows: [[String]] = []
                while index < lines.count {
                    let rowTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !rowTrimmed.contains("|") { break }
                    guard let cells = splitTableRow(lines[index]) else { break }
                    rows.append(pad(cells, to: columnCount))
                    index += 1
                }
                blocks.append(.table(header: pad(header, to: columnCount), rows: rows))
                continue
            }

            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while index < lines.count {
                    let quoteTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
                    guard quoteTrimmed.hasPrefix(">") else { break }
                    var content = String(quoteTrimmed.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteLines.append(content)
                    index += 1
                }
                blocks.append(.quote(quoteLines.joined(separator: "\n")))
                continue
            }

            if let item = parseListItem(line) {
                blocks.append(.listItem(marker: item.marker, text: item.text, indent: item.indent))
                index += 1
                continue
            }

            var paragraphLines: [String] = []
            while index < lines.count {
                let raw = lines[index]
                let paragraphTrimmed = raw.trimmingCharacters(in: .whitespaces)
                if paragraphTrimmed.isEmpty { break }
                if !paragraphLines.isEmpty && isBlockStart(lines, at: index) { break }
                paragraphLines.append(raw)
                index += 1
            }
            if paragraphLines.isEmpty {
                index += 1
            } else {
                blocks.append(.paragraph(paragraphLines.joined(separator: "\n")))
            }
        }
        return blocks
    }

    private static func fenceMarker(_ trimmed: String) -> String? {
        if trimmed.hasPrefix("```") { return "```" }
        if trimmed.hasPrefix("~~~") { return "~~~" }
        return nil
    }

    private static func isClosingFence(_ trimmed: String, fence: String) -> Bool {
        guard let first = fence.first, trimmed.count >= 3 else { return false }
        return trimmed.allSatisfy { $0 == first }
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        let hashes = trimmed.prefix { $0 == "#" }
        guard (1...6).contains(hashes.count) else { return nil }
        let rest = trimmed.dropFirst(hashes.count)
        guard let first = rest.first, first == " " || first == "\t" else { return nil }
        let text = String(rest).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (hashes.count, text)
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { !$0.isWhitespace }
        guard compact.count >= 3, let first = compact.first else { return false }
        guard first == "-" || first == "*" || first == "_" else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func parseListItem(_ line: String) -> (marker: String, text: String, indent: Int)? {
        let leading = line.prefix { $0 == " " || $0 == "\t" }
        let indent = leading.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let rest = String(line.dropFirst(leading.count))
        guard !rest.isEmpty else { return nil }

        if rest.hasPrefix("- ") || rest.hasPrefix("* ") || rest.hasPrefix("+ ") {
            let content = String(rest.dropFirst(2))
            if content.hasPrefix("[ ] ") {
                return ("☐", String(content.dropFirst(4)), indent)
            }
            if content.hasPrefix("[x] ") || content.hasPrefix("[X] ") {
                return ("☑", String(content.dropFirst(4)), indent)
            }
            return (indent > 0 ? "◦" : "•", content, indent)
        }

        var digitEnd = rest.startIndex
        while digitEnd < rest.endIndex, rest[digitEnd].isNumber {
            digitEnd = rest.index(after: digitEnd)
        }
        if digitEnd > rest.startIndex, digitEnd < rest.endIndex,
           rest[digitEnd] == "." || rest[digitEnd] == ")" {
            let afterPunctuation = rest.index(after: digitEnd)
            if afterPunctuation < rest.endIndex, rest[afterPunctuation] == " " {
                let number = String(rest[rest.startIndex..<digitEnd])
                let contentStart = rest.index(after: afterPunctuation)
                return (number + ".", String(rest[contentStart...]), indent)
            }
        }
        return nil
    }

    private static func isBlockStart(_ lines: [String], at index: Int) -> Bool {
        guard index < lines.count else { return false }
        let line = lines[index]
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return true }
        if fenceMarker(trimmed) != nil { return true }
        if parseHeading(trimmed) != nil { return true }
        if isHorizontalRule(trimmed) { return true }
        if trimmed.hasPrefix(">") { return true }
        if parseListItem(line) != nil { return true }
        if trimmed.contains("|"), index + 1 < lines.count, isTableSeparator(lines[index + 1]) { return true }
        return false
    }

    private static func splitTableRow(_ line: String) -> [String]? {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") else { return nil }
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.split(separator: "|", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        guard let cells = splitTableRow(line), !cells.isEmpty else { return false }
        for cell in cells {
            let trimmed = cell.trimmingCharacters(in: .whitespaces)
            guard trimmed.contains("-"), trimmed.allSatisfy({ $0 == "-" || $0 == ":" }) else { return false }
        }
        return true
    }

    private static func pad(_ cells: [String], to count: Int) -> [String] {
        if cells.count >= count { return cells }
        return cells + Array(repeating: "", count: count - cells.count)
    }
}
