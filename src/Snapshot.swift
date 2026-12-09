#if !RELEASE
import AppKit
import WebKit

/// 离屏渲染出图，用于自检与文档截图：
/// MDReader --snapshot <input.md> <output.png> [width height]
final class SnapshotRunner: NSObject, WKNavigationDelegate {
    static var shared: SnapshotRunner?

    private let outputPath: String
    private let width: CGFloat
    private var webView: WKWebView!
    private var window: NSWindow!

    init(outputPath: String, width: CGFloat) {
        self.outputPath = outputPath
        self.width = width
    }

    static func run(markdownPath: String, outputPath: String, width: CGFloat, height: CGFloat, dark: Bool) -> Never {
        let url = URL(fileURLWithPath: markdownPath).standardizedFileURL
        guard let text = TextLoader.read(url) else {
            FileHandle.standardError.write("读取失败: \(markdownPath)\n".data(using: .utf8)!)
            exit(2)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if dark { app.appearance = NSAppearance(named: .darkAqua) }

        let cfg = WKWebViewConfiguration()

        let runner = SnapshotRunner(outputPath: outputPath, width: width)
        SnapshotRunner.shared = runner

        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: cfg)
        runner.webView = web
        web.navigationDelegate = runner

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.contentView = web
        win.alphaValue = 0.02
        win.setFrameOrigin(NSPoint(x: 0, y: 0))
        win.orderFrontRegardless()
        runner.window = win

        let html = MdDoc.html(markdown: text, title: url.lastPathComponent, meta: "", base: url, snapshot: true, restoreY: 0)
        web.loadHTMLString(html, baseURL: url.deletingLastPathComponent())
        app.run()
        exit(0)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            webView.evaluateJavaScript("document.body.scrollHeight") { value, _ in
                let h = (value as? NSNumber)?.doubleValue ?? Double(self.webView.frame.height)
                let contentHeight = max(400, min(h + 112, 20000))
                self.webView.frame = NSRect(x: 0, y: 0, width: self.width, height: contentHeight)
                self.window.setContentSize(NSSize(width: self.width, height: contentHeight))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                    self.snapshot(size: NSSize(width: self.width, height: contentHeight))
                }
            }
        }
    }

    private func snapshot(size: NSSize) {
        let cfg = WKSnapshotConfiguration()
        cfg.rect = NSRect(x: 0, y: 0, width: size.width, height: size.height)
        webView.takeSnapshot(with: cfg) { image, error in
            guard let image,
                  let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else {
                FileHandle.standardError.write("快照失败: \(error?.localizedDescription ?? "unknown")\n".data(using: .utf8)!)
                exit(3)
            }
            do {
                try png.write(to: URL(fileURLWithPath: self.outputPath))
                print("已输出: \(self.outputPath) (\(Int(size.width))x\(Int(size.height)))")
                exit(0)
            } catch {
                FileHandle.standardError.write("写入失败: \(error)\n".data(using: .utf8)!)
                exit(4)
            }
        }
    }
}

#endif
