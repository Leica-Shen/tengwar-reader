import Foundation

struct Sheet {
    let name: String
    var rows: [[String]]
    var truncated: Bool = false
}

/// 轻量 xlsx 读取：unzip 取 XML + Foundation XMLParser 解析。
/// 只保留前若干行列，避免大表吃掉内存。
enum XlsxReader {
    static let maxRows = 600
    static let maxCols = 40

    static func read(_ url: URL) -> [Sheet]? {
        guard let entries = listEntries(url) else { return nil }
        guard entries.contains(where: { $0.hasPrefix("xl/workbook.xml") }) else { return nil }

        var shared: [String] = []
        if let data = unzip(url, "xl/sharedStrings.xml") {
            shared = SharedStringsParser.parse(data)
        }

        var relTargets: [String: String] = [:]
        if let data = unzip(url, "xl/_rels/workbook.xml.rels") {
            relTargets = RelsParser.parse(data)
        }

        var sheetRefs: [(name: String, target: String)] = []
        if let data = unzip(url, "xl/workbook.xml") {
            sheetRefs = WorkbookParser.parse(data).compactMap { ref in
                let target = relTargets[ref.rid] ?? "worksheets/sheet\(ref.index).xml"
                let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
                return (ref.name, path)
            }
        }
        if sheetRefs.isEmpty {
            sheetRefs = entries.filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
                .sorted()
                .enumerated()
                .map { (index, path) in ("Sheet \(index + 1)", path) }
        }

        var sheets: [Sheet] = []
        for ref in sheetRefs.prefix(12) {
            guard let data = unzip(url, ref.target) else { continue }
            let rows = SheetParser.parse(data, shared: shared, maxRows: maxRows, maxCols: maxCols)
            sheets.append(Sheet(name: ref.name, rows: rows))
        }
        return sheets.isEmpty ? nil : sheets
    }

    // MARK: - 进程调用

    private static func runUnzip(_ args: [String]) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return data.isEmpty ? nil : data
    }

    private static func unzip(_ archive: URL, _ entry: String) -> Data? {
        runUnzip(["-p", archive.path, entry])
    }

    private static func listEntries(_ archive: URL) -> [String]? {
        guard let data = runUnzip(["-Z1", archive.path]),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text.split(separator: "\n").map(String.init)
    }
}

// MARK: - 解析器

private final class SharedStringsParser: NSObject, XMLParserDelegate {
    private var items: [String] = []
    private var current: String = ""
    private var inSI = false
    private var inT = false

    static func parse(_ data: Data) -> [String] {
        let p = SharedStringsParser()
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.parse()
        return p.items
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "si" { inSI = true; current = "" }
        if name == "t" { inT = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inSI && inT { current += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                qualifiedName: String?) {
        if name == "t" { inT = false }
        if name == "si" { items.append(current); inSI = false }
    }
}

private final class RelsParser: NSObject, XMLParserDelegate {
    private var map: [String: String] = [:]

    static func parse(_ data: Data) -> [String: String] {
        let p = RelsParser()
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.parse()
        return p.map
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "Relationship", let id = attributes["Id"], let target = attributes["Target"] {
            map[id] = target
        }
    }
}

private final class WorkbookParser: NSObject, XMLParserDelegate {
    struct Ref { let name: String; let rid: String; let index: Int }
    private var refs: [Ref] = []

    static func parse(_ data: Data) -> [Ref] {
        let p = WorkbookParser()
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.parse()
        return p.refs
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        guard name == "sheet" else { return }
        let title = attributes["name"] ?? "Sheet \(refs.count + 1)"
        let rid = attributes["r:id"] ?? attributes["id"] ?? ""
        refs.append(Ref(name: title, rid: rid, index: refs.count + 1))
    }
}

private final class SheetParser: NSObject, XMLParserDelegate {
    private let shared: [String]
    private let maxRows: Int
    private let maxCols: Int
    private var rows: [[String]] = []
    private var row: [String] = []
    private var rowIndex = 0
    private var cellCol = -1
    private var cellType = ""
    private var value = ""
    private var inValue = false
    private var inInline = false
    private var stop = false

    init(shared: [String], maxRows: Int, maxCols: Int) {
        self.shared = shared
        self.maxRows = maxRows
        self.maxCols = maxCols
    }

    static func parse(_ data: Data, shared: [String], maxRows: Int, maxCols: Int) -> [[String]] {
        let p = SheetParser(shared: shared, maxRows: maxRows, maxCols: maxCols)
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.parse()
        return p.rows
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if stop { return }
        switch name {
        case "row":
            rowIndex += 1
            row = []
            if rowIndex > maxRows { stop = true; parser.abortParsing() }
        case "c":
            cellCol = Self.columnIndex(attributes["r"] ?? "")
            cellType = attributes["t"] ?? ""
            value = ""
        case "v":
            inValue = true
        case "t":
            if inInline { inValue = true }
        case "is":
            inInline = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inValue { value += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                qualifiedName: String?) {
        if stop { return }
        switch name {
        case "v":
            inValue = false
        case "t":
            inValue = false
        case "is":
            inInline = false
        case "c":
            guard cellCol >= 0, cellCol < maxCols else { cellCol = -1; return }
            var text = value
            if cellType == "s", let idx = Int(value), idx < shared.count {
                text = shared[idx]
            } else if cellType == "b" {
                text = value == "1" ? "TRUE" : "FALSE"
            } else if cellType.isEmpty || cellType == "n" {
                text = Self.trimNumber(value)
            }
            while row.count < cellCol { row.append("") }
            row.append(text)
            cellCol = -1
            value = ""
        case "row":
            if !row.isEmpty { rows.append(row) }
            row = []
        default:
            break
        }
    }

    static func columnIndex(_ ref: String) -> Int {
        var idx = 0
        for ch in ref.uppercased().unicodeScalars {
            guard ch.value >= 65, ch.value <= 90 else { break }
            idx = idx * 26 + Int(ch.value - 64)
        }
        return idx - 1
    }

    static func trimNumber(_ s: String) -> String {
        guard let d = Double(s) else { return s }
        if d == d.rounded(), abs(d) < 1e15 { return String(Int64(d)) }
        return String(format: "%.6g", d)
    }
}
