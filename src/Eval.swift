#if !RELEASE
import AppKit
import WebKit

/// 调试用：加载页面后执行一段 JS 并打印结果
/// MDReader --eval <file.md> "<js expression>"
final class EvalRunner: NSObject, WKNavigationDelegate {
    static var shared: EvalRunner?
    private let expr: String
    private var webView: WKWebView!

    init(expr: String) { self.expr = expr }

    static func run(markdownPath: String, expr: String) -> Never {
        let url = URL(fileURLWithPath: markdownPath).standardizedFileURL
        guard let text = TextLoader.read(url) else { exit(2) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let runner = EvalRunner(expr: expr)
        EvalRunner.shared = runner

        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        web.navigationDelegate = runner
        runner.webView = web
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = web
        win.alphaValue = 0.01
        win.orderFrontRegardless()
        let ext = url.pathExtension.lowercased()
        let html: String
        if ["xlsx", "csv", "tsv", "npy"].contains(ext) {
            let sheets: [Sheet]
            if ext == "csv" { sheets = CsvReader.read(url) ?? [] }
            else if ext == "tsv" { sheets = CsvReader.read(url, separator: "\t") ?? [] }
            else if ext == "npy" { sheets = NpyReader.read(url) ?? [] }
            else { sheets = XlsxReader.read(url) ?? [] }
            html = MdDoc.spreadsheet(sheets: sheets, title: url.lastPathComponent, meta: "", base: url, restoreY: 0)
        } else {
            html = MdDoc.html(markdown: text, title: url.lastPathComponent,
                              meta: "", base: url, snapshot: true, restoreY: 0)
        }
        web.loadHTMLString(html, baseURL: url.deletingLastPathComponent())
        app.run()
        exit(0)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            webView.evaluateJavaScript(self.expr) { value, error in
                if let error {
                    print("JS ERROR: \(error.localizedDescription)")
                } else {
                    print("JS RESULT: \(String(describing: value))")
                }
                exit(0)
            }
        }
    }
}

#endif
