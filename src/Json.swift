import Foundation

/// JSON 只读视图：解析 → 带折叠的语法着色 HTML
enum JsonReader {
    static let maxDepth = 40
    static let maxNodes = 60_000

    struct Result {
        let html: String
        let meta: String
        let error: String?
    }

    static func render(_ url: URL) -> Result? {
        guard let text = TextLoader.read(url) else { return nil }
        let data = Data(text.utf8)

        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            // 不是合法 JSON：原样展示并标注错误
            let escaped = esc(text)
            return Result(html: "<pre class=\"json-raw\">\(escaped)</pre>",
                          meta: "\(text.count) 字符 · 不是合法 JSON", error: "不是合法 JSON")
        }

        var counter = 0
        var truncated = false
        let body = renderNode(object, indent: 0, counter: &counter, truncated: &truncated)

        let rootKind: String
        if object is [String: Any] { rootKind = "对象" }
        else if object is [Any] { rootKind = "数组" }
        else { rootKind = "值" }

        return Result(html: body,
                      meta: "\(rootKind) · \(counter) 个节点" + (truncated ? " · 已截断" : ""),
                      error: nil)
    }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func renderNode(_ value: Any, indent: Int, counter: inout Int, truncated: inout Bool, comma: String = "") -> String {
        if counter > maxNodes { truncated = true; return "<span class=\"j-null\">…</span>" }
        counter += 1

        if let dict = value as? [String: Any] {
            if dict.isEmpty { return "<span class=\"j-punct\">{}</span>" + (comma.isEmpty ? "" : "<span class=\"j-comma\">\(comma)</span>") }
            let keys = dict.keys.sorted()
            var parts: [String] = []
            for (idx, key) in keys.enumerated() {
                if counter > maxNodes { truncated = true; break }
                let tail = idx == keys.count - 1 ? "" : ","
                let v = renderNode(dict[key] ?? NSNull(), indent: indent + 1, counter: &counter, truncated: &truncated, comma: tail)
                parts.append("<div class=\"j-entry\"><span class=\"j-key\">\"\(esc(key))\"</span><span class=\"j-punct\">: </span>\(v)</div>")
            }
            return "<details class=\"j-node\" open><summary><span class=\"j-punct\">{</span>"
                + "<span class=\"j-count\">\(dict.count)</span></summary>"
                + "<div class=\"j-children\">\(parts.joined())</div>"
                + "<div class=\"j-close\"><span class=\"j-punct\">}</span><span class=\"j-comma\">\(comma)</span></div></details>"
        }

        if let arr = value as? [Any] {
            if arr.isEmpty { return "<span class=\"j-punct\">[]</span>" + (comma.isEmpty ? "" : "<span class=\"j-comma\">\(comma)</span>") }
            var parts: [String] = []
            for (idx, item) in arr.enumerated() {
                if counter > maxNodes { truncated = true; break }
                let tail = idx == arr.count - 1 ? "" : ","
                let v = renderNode(item, indent: indent + 1, counter: &counter, truncated: &truncated, comma: tail)
                parts.append("<div class=\"j-entry\">\(v)</div>")
            }
            return "<details class=\"j-node\" open><summary><span class=\"j-punct\">[</span>"
                + "<span class=\"j-count\">\(arr.count)</span></summary>"
                + "<div class=\"j-children\">\(parts.joined())</div>"
                + "<div class=\"j-close\"><span class=\"j-punct\">]</span><span class=\"j-comma\">\(comma)</span></div></details>"
        }

        let tail = comma.isEmpty ? "" : "<span class=\"j-comma\">\(comma)</span>"
        if let str = value as? String {
            return "<span class=\"j-string\">\"\(esc(str))\"</span>" + tail
        }
        if let num = value as? NSNumber {
            // Bool 与数字在 NSNumber 里区分
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return "<span class=\"j-bool\">\(num.boolValue ? "true" : "false")</span>" + tail
            }
            return "<span class=\"j-number\">\(num)</span>" + tail
        }
        return "<span class=\"j-null\">null</span>" + tail
    }
}
