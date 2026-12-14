import Foundation

/// NumPy .npy 读取：解析头部（dtype / 形状 / 存储序），按二维表格输出。
/// 多维数组按「前导维展平为切片」分表展示，只保留前若干行列，避免大数组吃内存。
enum NpyReader {
    static let maxRows = 600
    static let maxCols = 40
    static let maxSlices = 12

    static func read(_ url: URL) -> [Sheet]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let magic: [UInt8] = [0x93, 0x4E, 0x55, 0x4D, 0x50, 0x59] // \x93NUMPY
        guard data.count > 10, Array(data.prefix(6)) == magic else { return nil }

        let major = data[6]
        let headerLen: Int
        let headerStart: Int
        if major == 1 {
            headerLen = Int(data[8]) | (Int(data[9]) << 8)
            headerStart = 10
        } else {
            guard data.count > 12 else { return nil }
            headerLen = Int(data[8]) | (Int(data[9]) << 8) | (Int(data[10]) << 16) | (Int(data[11]) << 24)
            headerStart = 12
        }
        guard headerStart + headerLen <= data.count else { return nil }
        guard let header = String(data: data.subdata(in: headerStart..<(headerStart + headerLen)), encoding: .ascii) else { return nil }

        guard let descr = match(header, "descr", "'([^']+)'"),
              let shapeStr = match(header, "shape", "\\(([^)]*)\\)"),
              let order = match(header, "fortran_order", "(True|False)") else { return nil }

        let shape = shapeStr.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        let fortran = order == "True"
        guard let dtype = DType(descr) else { return nil }

        let total = shape.reduce(1, *)
        let payloadStart = headerStart + headerLen
        guard data.count >= payloadStart + total * dtype.size else { return nil }

        let payload = data.subdata(in: payloadStart..<data.count)

        // 维度归一：标量→1×1；1 维→1×N；2 维→M×N；>2 维→切片
        var slices: [[[String]]] = []
        let shapeName = shape.isEmpty ? "()" : "(" + shape.map(String.init).joined(separator: ", ") + ")"

        if shape.count <= 1 {
            let n = shape.first ?? 1
            var row: [String] = []
            for i in 0..<min(n, maxCols) { row.append(dtype.string(payload, i, fortran: false)) }
            slices.append([row])
        } else if shape.count == 2 {
            slices.append(matrix(payload, rows: shape[0], cols: shape[1], dtype: dtype, fortran: fortran))
        } else {
            let rows = shape[shape.count - 2]
            let cols = shape[shape.count - 1]
            let sliceCount = min(total / max(1, rows * cols), maxSlices)
            for s in 0..<sliceCount {
                let base = s * rows * cols
                slices.append(matrix(payload, rows: rows, cols: cols, dtype: dtype, fortran: fortran, offset: base))
            }
        }

        var sheets: [Sheet] = []
        for (i, grid) in slices.enumerated() {
            let name: String
            if slices.count == 1 {
                name = "\(dtype.descr) · \(shapeName)"
            } else {
                name = "slice \(i) · \(shapeName)"
            }
            let truncated = (shape.count == 2 && (shape[0] > maxRows || shape[1] > maxCols))
                || (shape.count > 2 && (shape[shape.count - 2] > maxRows || shape[shape.count - 1] > maxCols))
                || (shape.last ?? 0) > maxCols || shape.first ?? 0 > maxRows
            sheets.append(Sheet(name: name, rows: grid, truncated: truncated))
        }
        return sheets.isEmpty ? nil : sheets
    }

    private static func matrix(_ payload: Data, rows: Int, cols: Int, dtype: DType,
                               fortran: Bool, offset: Int = 0) -> [[String]] {
        let r = min(rows, maxRows), c = min(cols, maxCols)
        var grid: [[String]] = []
        grid.reserveCapacity(r)
        for i in 0..<r {
            var line: [String] = []
            line.reserveCapacity(c)
            for j in 0..<c {
                let index = offset + (fortran ? j * rows + i : i * cols + j)
                line.append(dtype.string(payload, index, fortran: false))
            }
            grid.append(line)
        }
        return grid
    }

    private static func match(_ text: String, _ key: String, _ pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: "'" + key + "'\\s*:\\s*" + pattern) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private struct DType {
        let descr: String
        let kind: Character
        let size: Int
        let bigEndian: Bool

        init?(_ descr: String) {
            self.descr = descr
            guard let order = descr.first, let kindChar = descr.dropFirst().first else { return nil }
            bigEndian = order == ">"
            kind = kindChar
            guard let size = Int(descr.dropFirst(2)) else { return nil }
            self.size = size
        }

        func string(_ payload: Data, _ index: Int, fortran: Bool) -> String {
            let start = index * size
            guard start + size <= payload.count else { return "" }
            var raw = [UInt8](payload[start..<(start + size)])
            if bigEndian { raw.reverse() }

            switch kind {
            case "f":
                switch size {
                case 2:
                    let bits = UInt16(raw[0]) | (UInt16(raw[1]) << 8)
                    return format(Double(Float16(bitPattern: bits)))
                case 4:
                    let bits = raw.withUnsafeBytes { $0.load(as: UInt32.self) }
                    return format(Double(Float(bitPattern: bits)))
                case 8:
                    let bits = raw.withUnsafeBytes { $0.load(as: UInt64.self) }
                    return format(Double(bitPattern: bits))
                default: return ""
                }
            case "i":
                var v: Int64 = 0
                for (i, b) in raw.enumerated() { v |= Int64(b) << (8 * i) }
                if size < 8, raw.last ?? 0 >= 0x80 { v -= Int64(1) << (8 * size) }   // 符号扩展
                return String(v)
            case "u":
                var v: UInt64 = 0
                for (i, b) in raw.enumerated() { v |= UInt64(b) << (8 * i) }
                return String(v)
            case "b":
                return raw.first.map { $0 != 0 ? "True" : "False" } ?? ""
            case "S":
                return String(decoding: raw.filter { $0 != 0 }, as: UTF8.self)
            default:
                return ""
            }
        }

        private func format(_ v: Double) -> String {
            if v.isNaN { return "nan" }
            if v.isInfinite { return v > 0 ? "inf" : "-inf" }
            if v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
            return String(format: "%.6g", v)
        }
    }
}
