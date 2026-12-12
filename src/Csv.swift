import Foundation

/// CSV / TSV 读取：自动识别分隔符、去 BOM、补齐列、超限标注
enum CsvReader {
    static let maxRows = 2000
    static let maxCols = 40

    /// separator 为 nil 时自动探测（, ; \t |）
    static func read(_ url: URL, separator: Character? = nil) -> [Sheet]? {
        guard var text = TextLoader.read(url) else { return nil }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }

        let sep = separator ?? detectSeparator(in: text)

        var rows: [[String]] = []
        var field = ""
        var row: [String] = []
        var inQuotes = false
        var hitLimit = false
        var it = text.makeIterator()

        func endField() { row.append(field); field = "" }
        func endRow() {
            endField()
            if row.count > maxCols { row = Array(row.prefix(maxCols)) }
            if !row.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                if rows.count < maxRows { rows.append(row) } else { hitLimit = true }
            }
            row = []
        }

        while let ch = it.next() {
            if inQuotes {
                if ch == "\"" {
                    if let next = it.next() {
                        if next == "\"" { field.append("\"") }
                        else {
                            inQuotes = false
                            switch next {
                            case sep: endField()
                            case "\n": endRow()
                            case "\r": break
                            default: field.append(next)
                            }
                        }
                    } else { inQuotes = false }
                } else {
                    field.append(ch)
                }
                continue
            }
            switch ch {
            case "\"" where field.isEmpty: inQuotes = true
            case sep: endField()
            case "\n": endRow()
            case "\r": break
            default: field.append(ch)
            }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }

        guard !rows.isEmpty else { return nil }

        // 列数补齐，避免网格错位
        let width = rows.map(\.count).max() ?? 0
        if width > 0 {
            for i in rows.indices where rows[i].count < width {
                rows[i] += Array(repeating: "", count: width - rows[i].count)
            }
        }

        let name = url.deletingPathExtension().lastPathComponent
        return [Sheet(name: name, rows: rows, truncated: hitLimit)]
    }

    /// 在前若干行里挑出「引号外出现次数最多」的候选分隔符
    static func detectSeparator(in text: String) -> Character {
        let candidates: [Character] = [",", "\t", ";", "|"]
        var counts: [Character: Int] = [:]
        var inQuotes = false
        var lineBreaks = 0
        for ch in text {
            if ch == "\"" { inQuotes.toggle(); continue }
            if inQuotes { continue }
            if ch == "\n" { lineBreaks += 1; if lineBreaks >= 20 { break }; continue }
            if candidates.contains(ch) { counts[ch, default: 0] += 1 }
        }
        return counts.max { $0.value < $1.value }?.key ?? ","
    }
}
