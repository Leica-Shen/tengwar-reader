import Foundation

/// 简易 CSV / TSV 读取（支持引号包裹与转义双引号）
enum CsvReader {
    static let maxRows = 2000
    static let maxCols = 40

    static func read(_ url: URL, separator: Character = ",") -> [Sheet]? {
        guard let text = TextLoader.read(url) else { return nil }
        var rows: [[String]] = []
        var field = ""
        var row: [String] = []
        var inQuotes = false
        var iterator = text.makeIterator()

        func endField() {
            row.append(field)
            field = ""
        }
        func endRow() {
            endField()
            if row.count > maxCols { row = Array(row.prefix(maxCols)) }
            if !row.allSatisfy({ $0.isEmpty }) && rows.count < maxRows { rows.append(row) }
            row = []
        }

        while let ch = iterator.next() {
            if inQuotes {
                if ch == "\"" {
                    // 双引号转义
                    if let next = iterator.next() {
                        if next == "\"" { field.append("\"") }
                        else {
                            inQuotes = false
                            if next == separator { endField() }
                            else if next == "\n" { endRow() }
                            else if next == "\r" { /* 忽略 */ }
                            else { field.append(next) }
                        }
                    } else { inQuotes = false }
                } else {
                    field.append(ch)
                }
                continue
            }
            switch ch {
            case "\"" where field.isEmpty: inQuotes = true
            case separator: endField()
            case "\n": endRow()
            case "\r": break
            default: field.append(ch)
            }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }

        guard !rows.isEmpty else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        return [Sheet(name: name, rows: rows)]
    }
}
