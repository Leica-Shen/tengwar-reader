import AppKit
import WebKit
import UniformTypeIdentifiers

final class DropView: NSView {
    var onDrop: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func urls(_ info: NSDraggingInfo) -> [URL] {
        let items = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) ?? []
        return items.compactMap { ($0 as? URL) }.filter { !$0.hasDirectoryPath }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        urls(sender).isEmpty ? [] : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let first = urls(sender).first else { return false }
        onDrop?([first])
        return true
    }
}

/// 顶部可拖动条：整窗玻璃化后仍能拖动窗口
final class DragStrip: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
}

/// 悬浮查找栏（原生控件，叠在 Web 视图之上）
final class FindBar: NSVisualEffectView, NSSearchFieldDelegate {
    let field = NSSearchField()
    let counter = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private let prevButton = NSButton()
    private let nextButton = NSButton()

    var onQuery: ((String, Bool) -> Void)?   // (query, backwards)
    var onClose: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
        alphaValue = 0

        field.placeholderString = "在文档中查找"
        field.font = .systemFont(ofSize: 12)
        field.focusRingType = .none
        field.delegate = self
        field.sendsWholeSearchString = false
        field.sendsSearchStringImmediately = true
        field.target = self
        field.action = #selector(nextMatch)

        counter.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        counter.textColor = .secondaryLabelColor
        counter.alignment = .center

        func iconButton(_ symbol: String, _ action: Selector) -> NSButton {
            let b = NSButton()
            b.bezelStyle = .inline
            b.isBordered = false
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            b.imagePosition = .imageOnly
            b.contentTintColor = .secondaryLabelColor
            b.target = self
            b.action = action
            b.translatesAutoresizingMaskIntoConstraints = false
            return b
        }

        closeButton.bezelStyle = .inline
        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭")
        closeButton.contentTintColor = .tertiaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeSelf)
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        let prev = iconButton("chevron.up", #selector(prevMatch))
        let next = iconButton("chevron.down", #selector(nextMatch))
        prevButton.isHidden = true
        nextButton.isHidden = true

        let stack = NSStackView(views: [field, counter, prev, next, closeButton])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            field.widthAnchor.constraint(equalToConstant: 190),
            counter.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setCount(_ text: String) { counter.stringValue = text }

    @objc private func closeSelf() {
        onClose?()
    }

    @objc private func nextMatch() {
        onQuery?(field.stringValue, false)
    }

    @objc private func prevMatch() {
        onQuery?(field.stringValue, true)
    }

    func controlTextDidChange(_ obj: Notification) {
        onQuery?(field.stringValue, false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            closeSelf()
            return true
        }
        return false
    }
}

enum DocFormat: String, CaseIterable {
    case md, txt, csv, tsv, json, tgw
    var display: String {
        switch self {
        case .md: return "Markdown"
        case .txt: return "纯文本"
        case .csv: return "CSV"
        case .tsv: return "TSV"
        case .json: return "JSON"
        case .tgw: return "TGW 加密"
        }
    }
}

final class ViewerWindowController: NSWindowController, WKScriptMessageHandler, WKNavigationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var webView: WKWebView?
    private var welcomeView: NSView?
    private var dropContainer: DropView?
    private var findBar: FindBar?
    private var currentURL: URL?
    private var watcher: DispatchSourceFileSystemObject?
    private var pendingScroll: CGFloat?
    private var reloadWork: DispatchWorkItem?
    private var pendingToast: String?
    private var isFirstPaint = true
    private var isSpreadsheet = false
    private var isJSON = false
    private var didPlayLaunch = false
    private var launchProgress: LaunchProgressView?
    private var cachedHTMLKey: String?
    private var cachedHTML: String?
    private var cachedMeta: String?
    private var displayName: String?
    private var currentVault: TgwCrypto.Vault?
    private var currentVaultURL: URL?
    private var currentEntryIndex: Int?
    private var isNewDocument = false
    private var currentReadOnly = false
    private var newDocFormat: DocFormat = .md
    private var encryptedSource: URL?

    private let recentsKey = "MD.recent"
    private let lastFileKey = "MD.lastFile"
    private let scrollKey = "MD.scroll"
    private let themeKey = "MD.theme"

    var fontSize: CGFloat {
        didSet {
            UserDefaults.standard.set(Double(fontSize), forKey: "MD.fontSize")
            applyFontSize()
        }
    }

    init() {
        let stored = UserDefaults.standard.double(forKey: "MD.fontSize")
        fontSize = stored > 0 ? CGFloat(stored) : 16

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Tengwar Reader"
        window.minSize = NSSize(width: 460, height: 380)
        window.center()
        window.setFrameAutosaveName("MDViewerMainWindow")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.acceptsMouseMovedEvents = true

        let container = DropView(frame: window.contentLayoutRect)
        container.autoresizingMask = [.width, .height]

        let effect = NSVisualEffectView(frame: container.bounds)
        effect.material = .underWindowBackground
        effect.blendingMode = .behindWindow
        effect.state = .followsWindowActiveState
        effect.autoresizingMask = [.width, .height]
        container.addSubview(effect)

        let welcome = ViewerWindowController.makeWelcomeView(frame: container.bounds)
        container.addSubview(welcome)

        let strip = DragStrip(frame: NSRect(x: 0, y: container.bounds.height - 28,
                                            width: container.bounds.width, height: 28))
        strip.autoresizingMask = [.width, .minYMargin]
        container.addSubview(strip)

        window.contentView = container

        super.init(window: window)

        dropContainer = container
        welcomeView = welcome
        container.onDrop = { [weak self] urls in
            if let first = urls.first { self?.open(url: first) }
        }
        WeakScriptProxy.shared.owner = self
        window.delegate = self

        applySavedTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        stopWatching()
        if let work = reloadWork { work.cancel() }
    }

    // MARK: - 外观

    private func applySavedTheme() {
        let theme = UserDefaults.standard.string(forKey: themeKey) ?? "system"
        switch theme {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }

    @objc func setThemeSystem(_ sender: Any?) { storeTheme("system") }
    @objc func setThemeLight(_ sender: Any?) { storeTheme("light") }
    @objc func setThemeDark(_ sender: Any?) { storeTheme("dark") }

    private func storeTheme(_ theme: String) {
        UserDefaults.standard.set(theme, forKey: themeKey)
        applySavedTheme()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        showToast(theme == "system" ? "外观：跟随系统" : (theme == "light" ? "外观：浅色" : "外观：深色"))
    }

    // MARK: - 渲染层

    private func ensureWebView() -> WKWebView {
        if let webView { return webView }

        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(WeakScriptProxy.shared, name: "mdviewer")
        cfg.websiteDataStore = .nonPersistent()
        cfg.preferences.isFraudulentWebsiteWarningEnabled = false
        if #available(macOS 13.3, *) { cfg.preferences.isElementFullscreenEnabled = false }

        let view = WKWebView(frame: .zero, configuration: cfg)
        view.underPageBackgroundColor = .clear
        if view.responds(to: NSSelectorFromString("setDrawsBackground:")) {
            view.setValue(false, forKey: "drawsBackground")
        }
        if #available(macOS 13.3, *) { view.isInspectable = false }
        view.navigationDelegate = self
        view.frame = dropContainer?.bounds ?? .zero
        view.autoresizingMask = [.width, .height]
        dropContainer?.addSubview(view)
        if let progress = launchProgress {
            dropContainer?.addSubview(progress, positioned: .above, relativeTo: nil)
        }
        welcomeView?.isHidden = true
        webView = view
        return view
    }

    private static func makeWelcomeView(frame: NSRect) -> NSView {
        let container = NSView(frame: frame)
        container.autoresizingMask = [.width, .height]

        let title = NSTextField(labelWithString: "Tengwar Reader")
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        title.textColor = .labelColor
        title.alignment = .center

        let hint = NSTextField(labelWithString: "把 .md 文件拖到这里，或按 ⌘O 打开")
        hint.font = .systemFont(ofSize: 13)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center

        let sub = NSTextField(labelWithString: "在 Finder 里双击 Markdown 文件也会用它打开")
        sub.font = .systemFont(ofSize: 12)
        sub.textColor = .tertiaryLabelColor
        sub.alignment = .center

        let stack = NSStackView(views: [title, hint, sub])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        return container
    }

    /// 当前展示用的文件名：加密条目用原始名，普通文件用磁盘上的真实文件名
    private func displayTitle(for url: URL) -> String {
        displayName ?? url.lastPathComponent
    }

    // MARK: - 打开与渲染

    func open(url: URL) {
        let std = url.standardizedFileURL
        if ["tgw", "tgwp"].contains(std.pathExtension.lowercased()) {
            openEncrypted(std)
            return
        }
        encryptedSource = nil
        displayName = nil
        currentReadOnly = false
        UserDefaults.standard.set(std.path, forKey: lastFileKey)
        let ext = std.pathExtension.lowercased()
        isSpreadsheet = ["xlsx", "csv", "tsv", "npy"].contains(ext)
        isJSON = ext == "json"
        currentURL = std
        rememberRecent(std)
        reload(preserveScroll: false)
        startWatching(std)
    }

    /// 打开 .tgw：解密到缓存目录后按原格式渲染
    func openEncrypted(_ url: URL) {
        guard let blob = try? Data(contentsOf: url) else {
            showToast("无法读取文件"); return
        }
        do {
            let vault = try TgwCrypto.decrypt(blob)
            currentVault = vault
            currentVaultURL = url
            encryptedSource = url
            displayName = url.lastPathComponent
            rememberRecent(url)
            if vault.kind == "image" || url.pathExtension.lowercased() == "tgwp" {
                showGallery(vault, url: url)
            } else if vault.entries.count == 1 {
                showEntry(0)
            } else {
                showVaultIndex(vault, url: url)
            }
            startWatching(url)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func showGallery(_ vault: TgwCrypto.Vault, url: URL) {
        let items = vault.entries.map { e -> (name: String, mime: String, data: Data) in
            (e.name, TgwCrypto.mime(for: e.name), vault.data(for: e))
        }
        let html = MdDoc.gallery(items: items, note: vault.note, created: vault.created,
                                 title: url.lastPathComponent)
        let view = ensureWebView()
        view.loadHTMLString(html, baseURL: url.deletingLastPathComponent())
        window?.title = url.lastPathComponent
        window?.subtitle = "TGWP · \(vault.entries.count) 张图片"
        currentEntryIndex = nil
        displayName = url.lastPathComponent
    }

    /// 文件 → 加密图片为 .tgwp…
    @objc func encryptImagesToTGWP(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.title = "选择要加密的图片（png / jpg / jpeg / webp / svg）"
        var types: [UTType] = [.png, .jpeg, .svg]
        for ext in ["webp"] { if let t = UTType(filenameExtension: ext) { types.append(t) } }
        panel.allowedContentTypes = types
        panel.begin { [weak self] resp in
            guard resp == .OK, !panel.urls.isEmpty else { return }
            let inputs = panel.urls.compactMap { u -> TgwCrypto.Input? in
                guard TgwCrypto.isImageName(u.lastPathComponent), let d = try? Data(contentsOf: u) else { return nil }
                return TgwCrypto.Input(name: u.lastPathComponent, data: d)
            }
            guard !inputs.isEmpty else { self?.showToast("没有可用的图片"); return }
            let sealed = TgwCrypto.encrypt(files: inputs, kind: "image")
            guard !sealed.isEmpty else { self?.showToast("加密失败"); return }
            let first = panel.urls[0]
            let dest = inputs.count == 1
                ? first.deletingPathExtension().appendingPathExtension("tgwp")
                : first.deletingLastPathComponent().appendingPathComponent("图片档案.tgwp")
            do {
                try sealed.write(to: dest)
                self?.showToast("已加密 \(inputs.count) 张图片为 .tgwp")
            } catch { self?.showToast("写入失败") }
        }
    }

    private func showEntry(_ index: Int) {
        guard let vault = currentVault, index < vault.entries.count else { return }
        let entry = vault.entries[index]
        currentEntryIndex = index
        let ext = (entry.name as NSString).pathExtension.lowercased()
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("app.tengwar.reader/decrypted", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(UUID().uuidString + (ext.isEmpty ? "" : "." + ext))
        try? vault.data(for: entry).write(to: tmp)

        displayName = entry.name
        currentURL = tmp
        currentReadOnly = entry.readonly
        isSpreadsheet = ["xlsx", "csv", "tsv", "npy"].contains(ext)
        isJSON = ext == "json"
        reload(preserveScroll: false)
    }

    private func showVaultIndex(_ vault: TgwCrypto.Vault, url: URL) {
        let items = vault.entries.map { e -> [String: Any] in
            ["name": e.name, "size": e.size, "sha": String(e.sha256.prefix(12)),
             "ro": e.readonly, "nd": e.nodelete]
        }
        let html = MdDoc.vaultIndex(items: items, note: vault.note,
                                    created: vault.created, title: url.lastPathComponent)
        let view = ensureWebView()
        view.loadHTMLString(html, baseURL: url.deletingLastPathComponent())
        window?.title = url.lastPathComponent
        window?.subtitle = "TGW v\(vault.version) · \(vault.entries.count) 个文件"
        currentEntryIndex = nil
    }

    /// 文件 → 加密为 .tgw…（可多选，打成档案包）
    @objc func encryptToTGW(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.title = "选择要加密的文件（可多选）"
        panel.begin { [weak self] resp in
            guard resp == .OK, !panel.urls.isEmpty else { return }
            let files = panel.urls.compactMap { u -> (name: String, data: Data)? in
                guard let d = try? Data(contentsOf: u) else { return nil }
                return (u.lastPathComponent, d)
            }
            guard !files.isEmpty else { self?.showToast("读取失败"); return }
            let inputs = self?.askPermissions(for: files) ?? []
            guard !inputs.isEmpty else { return }
            let sealed = TgwCrypto.encrypt(files: inputs)
            guard !sealed.isEmpty else { self?.showToast("加密失败"); return }
            let first = panel.urls[0]
            let dest = inputs.count == 1
                ? first.deletingPathExtension().appendingPathExtension("tgw")
                : first.deletingLastPathComponent().appendingPathComponent("档案.tgw")
            do {
                try sealed.write(to: dest)
                self?.showToast(inputs.count == 1 ? "已加密为 .tgw" : "已打包 \(inputs.count) 个文件")
            } catch {
                self?.showToast("写入失败")
            }
        }
    }

    // MARK: - 新建 / 编辑 / 保存

    @objc func newDocument(_ sender: Any?) { startNewDocument(.md) }
    @objc func newMarkdown(_ sender: Any?) { startNewDocument(.md) }
    @objc func newPlainText(_ sender: Any?) { startNewDocument(.txt) }
    @objc func newCSV(_ sender: Any?) { startNewDocument(.csv) }
    @objc func newTSV(_ sender: Any?) { startNewDocument(.tsv) }
    @objc func newTGW(_ sender: Any?) { startNewDocument(.tgw) }

    private func startNewDocument(_ format: DocFormat) {
        isNewDocument = true
        newDocFormat = format
        currentReadOnly = false
        isFirstPaint = false
        encryptedSource = nil
        currentVault = nil
        currentEntryIndex = nil
        currentURL = nil
        isSpreadsheet = false
        stopWatching()
        let name = "未命名.\(format.rawValue)"
        displayName = name
        _ = ensureWebView()
        welcomeView?.isHidden = true
        let html = MdDoc.html(markdown: "", title: name, meta: "新文件 · \(format.display)",
                              base: nil, restoreY: 0, startEditing: true,
                              untitled: true, format: format.rawValue)
        webView?.loadHTMLString(html, baseURL: URL(fileURLWithPath: NSTemporaryDirectory()))
        window?.title = name
        window?.subtitle = "新文件 · \(format.display)"
    }

    /// 新建状态下切换格式
    private func changeNewDocumentFormat(_ ext: String) {
        guard isNewDocument, let f = DocFormat(rawValue: ext) else { return }
        newDocFormat = f
        let name = "未命名.\(f.rawValue)"
        displayName = name
        window?.title = name
        window?.subtitle = "新文件 · \(f.display)"
        webView?.evaluateJavaScript("window.__md && window.__md.setTitle(\"\(name)\");") { _, _ in }
    }

    @objc func toggleEdit(_ sender: Any?) {
        webView?.evaluateJavaScript("(function(){var b=document.getElementById('editBtn'); if(b) b.click();})()") { _, _ in }
    }

    @objc func saveDocument(_ sender: Any?) {
        webView?.evaluateJavaScript("(function(){var e=document.getElementById('editor'); return (e && !e.hidden) ? e.value : null;})()") { [weak self] value, _ in
            guard let self else { return }
            if let text = value as? String {
                self.saveText(text)
            } else if self.isNewDocument {
                self.saveText("")
            } else {
                self.showToast("先进入编辑模式")
            }
        }
    }

    private func saveText(_ text: String) {
        if currentReadOnly { showToast("该条目为只读，不可编辑"); return }
        if isNewDocument {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "未命名.\(newDocFormat.rawValue)"
            let primary = UTType(filenameExtension: newDocFormat.rawValue) ?? .plainText
            panel.allowedContentTypes = [primary]
            if newDocFormat == .tgw {
                panel.begin { [weak self] resp in
                    guard resp == .OK, let dest = panel.url, let self else { return }
                    let inner = dest.deletingPathExtension().lastPathComponent + ".md"
                    let sealed = TgwCrypto.encrypt(files: [TgwCrypto.Input(name: inner, data: Data(text.utf8))])
                    guard !sealed.isEmpty else { self.showToast("加密失败"); return }
                    do {
                        try sealed.write(to: dest)
                        self.isNewDocument = false
                        self.displayName = nil
                        self.openEncrypted(dest)
                        self.showToast("已保存为 .tgw")
                    } catch { self.showToast("写入失败") }
                }
                return
            }
            panel.begin { [weak self] resp in
                guard resp == .OK, let dest = panel.url, let self else { return }
                do {
                    try text.write(to: dest, atomically: true, encoding: .utf8)
                    self.finishNewDocument(dest)
                } catch { self.showToast("保存失败") }
            }
            return
        }

        if let src = encryptedSource, let vault = currentVault, let idx = currentEntryIndex {
            var files: [TgwCrypto.Input] = []
            for (i, e) in vault.entries.enumerated() {
                files.append(TgwCrypto.Input(name: e.name,
                                             data: i == idx ? Data(text.utf8) : vault.data(for: e),
                                             readonly: e.readonly, nodelete: e.nodelete))
            }
            let sealed = TgwCrypto.encrypt(files: files, note: vault.note)
            guard !sealed.isEmpty else { showToast("保存失败"); return }
            do {
                try sealed.write(to: src)
                showToast("已保存 · 已重新加密")
                openEncrypted(src)
            } catch { showToast("保存失败") }
            return
        }

        guard let url = currentURL else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            cachedHTMLKey = nil
            displayName = nil
            showToast("已保存")
            reload(preserveScroll: false)
        } catch { showToast("保存失败") }
    }

    private func finishNewDocument(_ dest: URL) {
        isNewDocument = false
        displayName = nil
        window?.title = dest.lastPathComponent
        encryptedSource = nil
        currentVault = nil
        currentEntryIndex = nil
        currentURL = dest
        let ext = dest.pathExtension.lowercased()
        isSpreadsheet = ["csv", "tsv", "xlsx", "npy"].contains(ext)
        isJSON = ext == "json"
        rememberRecent(dest)
        reload(preserveScroll: false)
        startWatching(dest)
    }

    /// 加密前逐文件询问：是否只读、是否不可删除
    private func askPermissions(for files: [(name: String, data: Data)]) -> [TgwCrypto.Input] {
        let alert = NSAlert()
        alert.messageText = "设置每个文件的权限"
        alert.informativeText = "勾选的条目在 .tgw 内不可编辑或不可删除（写入清单，受 AES-GCM 保护）。"
        alert.addButton(withTitle: "继续")
        alert.addButton(withTitle: "取消")

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.frame = NSRect(x: 0, y: 0, width: 360, height: 24 + 26 * files.count)

        var rows: [(NSTextField, NSButton, NSButton, (name: String, data: Data))] = []
        for (idx, f) in files.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 8
            let label = NSTextField(labelWithString: f.name)
            label.lineBreakMode = .byTruncatingMiddle
            label.widthAnchor.constraint(equalToConstant: 170).isActive = true
            let ro = NSButton(checkboxWithTitle: "只读", target: nil, action: nil)
            let nd = NSButton(checkboxWithTitle: "不可删", target: nil, action: nil)
            row.addArrangedSubview(label)
            row.addArrangedSubview(ro)
            row.addArrangedSubview(nd)
            row.frame = NSRect(x: 0, y: CGFloat(files.count - idx - 1) * 26, width: 360, height: 24)
            stack.addArrangedSubview(row)
            rows.append((label, ro, nd, f))
        }
        alert.accessoryView = stack
        guard alert.runModal() == .alertFirstButtonReturn else { return [] }
        return rows.map { (_, ro, nd, f) in
            TgwCrypto.Input(name: f.name, data: f.data, readonly: ro.state == .on, nodelete: nd.state == .on)
        }
    }

    /// 文件 → 从档案包移除当前条目
    @objc func deleteCurrentEntry(_ sender: Any?) {
        guard let src = encryptedSource, let vault = currentVault, let idx = currentEntryIndex else {
            showToast("当前不是 TGW 档案条目"); return
        }
        let entry = vault.entries[idx]
        if entry.nodelete { showToast("该条目被设为不可删除"); return }
        var files: [TgwCrypto.Input] = []
        for (i, e) in vault.entries.enumerated() where i != idx {
            files.append(TgwCrypto.Input(name: e.name, data: vault.data(for: e),
                                         readonly: e.readonly, nodelete: e.nodelete))
        }
        let remaining = files
        let alert = NSAlert()
        alert.messageText = "从档案包移除「\(entry.name)」？"
        alert.informativeText = "移除后会重新加密整个档案包，不可撤销。"
        alert.addButton(withTitle: "移除")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let sealed = TgwCrypto.encrypt(files: remaining, note: vault.note)
        guard !sealed.isEmpty else { showToast("写入失败"); return }
        do {
            try sealed.write(to: src)
            currentEntryIndex = nil
            showToast("已移除并重新加密")
            openEncrypted(src)
        } catch { showToast("写入失败") }
    }

    /// 文件 → 返回档案列表
    @objc func backToVault(_ sender: Any?) {
        guard let vault = currentVault, vault.entries.count > 1, let url = currentVaultURL else { return }
        showVaultIndex(vault, url: url)
    }

    /// 文件 → 导出解密副本…
    @objc func exportDecrypted(_ sender: Any?) {
        guard let vault = currentVault, let index = currentEntryIndex, index < vault.entries.count else {
            showToast("当前打开的不是 TGW 文件"); return
        }
        let entry = vault.entries[index]
        let panel = NSSavePanel()
        panel.nameFieldStringValue = entry.name
        panel.begin { [weak self] resp in
            guard resp == .OK, let dest = panel.url else { return }
            do {
                try vault.data(for: entry).write(to: dest)
                self?.showToast("已导出解密副本")
            } catch {
                self?.showToast("导出失败")
            }
        }
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "打开 Markdown 文件"
        var types: [UTType] = [.plainText]
        for ext in ["md", "json", "xlsx", "csv", "tsv", "npy", "tgw"] {
            if let t = UTType(filenameExtension: ext) { types.insert(t, at: 0) }
        }
        panel.allowedContentTypes = types
        panel.begin { [weak self] resp in
            guard resp == .OK, let u = panel.url else { return }
            self?.open(url: u)
        }
    }

    func reload(preserveScroll: Bool) {
        guard let url = currentURL else { return }
        if isSpreadsheet {
            reloadSpreadsheet(url: url, preserveScroll: preserveScroll)
            return
        }
        if isJSON {
            reloadJSON(url: url)
            return
        }
        guard let text = TextLoader.read(url) else {
            window?.title = url.lastPathComponent
            window?.subtitle = "无法读取文件"
            showToast("无法读取该文件")
            return
        }

        let restoreY: Int
        if preserveScroll {
            restoreY = pendingScroll.map { Int($0) } ?? savedScroll(for: url)
        } else {
            restoreY = savedScroll(for: url)
            pendingScroll = nil
        }

        // 超大文档截断，避免 Web 进程内存爆掉
        let hardLimit = 1_200_000
        var body = text
        var truncated = false
        if body.count > hardLimit {
            body = String(body.prefix(hardLimit))
            truncated = true
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let cacheKey = "\(url.path)|\(mtime)|\(fontSize)"
        if cachedHTMLKey == cacheKey, let cached = cachedHTML, let meta = cachedMeta {
            applyHTML(cached, meta: meta, url: url)
            return
        }

        let stats = TextLoader.stats(body)
        var statsText = "\(stats.chars) 字 · \(stats.lines) 行"
        if truncated { statsText += " · 已截断" }
        // 大文件在 autoreleasepool 内构建，避免中转字符串滞留
        var html = autoreleasepool { () -> String in
            MdDoc.html(markdown: body, title: displayTitle(for: url),
                       meta: statsText, base: url, restoreY: restoreY, readOnly: currentReadOnly)
        }

        cachedHTMLKey = cacheKey
        cachedHTML = html
        cachedMeta = statsText
        applyHTML(html, meta: statsText, url: url)
    }

    private func applyHTML(_ html: String, meta: String, url: URL) {
        let view = ensureWebView()
        let base = url.deletingLastPathComponent()

        if isFirstPaint || view.superview == nil {
            view.loadHTMLString(html, baseURL: base)
            isFirstPaint = false
        } else {
            crossfadeLoad(view: view, html: html, base: base)
        }

        window?.title = displayTitle(for: url)
        window?.subtitle = encryptedSource != nil ? "\(meta) · TGW" : "\(meta) · \(base.lastPathComponent)"
    }


    private func reloadJSON(url: URL) {
        guard let result = JsonReader.render(url) else {
            showToast("无法读取该文件")
            return
        }
        let html = MdDoc.jsonPage(body: result.html, title: url.lastPathComponent,
                                  meta: result.meta, restoreY: 0)
        let view = ensureWebView()
        if isFirstPaint {
            view.loadHTMLString(html, baseURL: url.deletingLastPathComponent())
            isFirstPaint = false
        } else {
            crossfadeLoad(view: view, html: html, base: url.deletingLastPathComponent())
        }
        window?.title = url.lastPathComponent
        window?.subtitle = result.meta
        if let err = result.error { showToast(err) }
    }

    private func reloadSpreadsheet(url: URL, preserveScroll: Bool) {
        let ext = url.pathExtension.lowercased()
        let parsed: [Sheet]?
        if ext == "csv" {
            parsed = CsvReader.read(url)
        } else if ext == "tsv" {
            parsed = CsvReader.read(url, separator: "\t")
        } else if ext == "npy" {
            parsed = NpyReader.read(url)
        } else {
            parsed = XlsxReader.read(url)
        }
        guard let sheets = parsed else {
            showToast("无法解析该文件")
            return
        }
        let rows = sheets.reduce(0) { $0 + $1.rows.count }
        var statsText = "\(sheets.count) 个工作表 · \(rows) 行"
        if sheets.contains(where: \.truncated) { statsText += " · 已截断" }
        let html = MdDoc.spreadsheet(sheets: sheets, title: displayTitle(for: url),
                                     meta: statsText, base: url, restoreY: 0)
        let view = ensureWebView()
        if isFirstPaint {
            view.loadHTMLString(html, baseURL: url.deletingLastPathComponent())
            isFirstPaint = false
        } else {
            crossfadeLoad(view: view, html: html, base: url.deletingLastPathComponent())
        }
        window?.title = displayTitle(for: url)
        window?.subtitle = encryptedSource != nil ? "\(statsText) · TGW" : statsText
    }

    /// 旧内容快照盖住新内容，再淡出，避免切换时的白闪
    private func crossfadeLoad(view: WKWebView, html: String, base: URL) {
        let overlay = NSImageView(frame: view.frame)
        overlay.autoresizingMask = [.width, .height]
        overlay.imageScaling = .scaleAxesIndependently
        overlay.wantsLayer = true

        view.takeSnapshot(with: nil) { image, _ in
            if let image {
                overlay.image = image
                self.dropContainer?.addSubview(overlay, positioned: .above, relativeTo: view)
            }
            view.loadHTMLString(html, baseURL: base)

            guard overlay.image != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.26
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    overlay.animator().alphaValue = 0
                } completionHandler: {
                    overlay.removeFromSuperview()
                }
            }
        }
    }

    private func scheduleReload() {
        reloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if let src = self.encryptedSource {
                self.pendingToast = "已随文件更新"
                self.openEncrypted(src)
                return
            }
            self.pendingToast = "已随文件更新"
            self.reload(preserveScroll: true)
            if let url = self.currentURL { self.startWatching(url) }
        }
        reloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    // MARK: - 文件监听

    private func startWatching(_ url: URL) {
        stopWatching()
        let fd = Darwin.open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete],
            queue: .main
        )
        src.setEventHandler { [weak self] in self?.scheduleReload() }
        src.setCancelHandler { Darwin.close(fd) }
        src.resume()
        watcher = src
    }

    private func stopWatching() {
        watcher?.cancel()
        watcher = nil
    }

    // MARK: - 记忆中继

    private func rememberRecent(_ url: URL) {
        var list = UserDefaults.standard.stringArray(forKey: recentsKey) ?? []
        list.removeAll { $0 == url.path }
        list.insert(url.path, at: 0)
        if list.count > 8 { list = Array(list.prefix(8)) }
        UserDefaults.standard.set(list, forKey: recentsKey)
    }

    private func savedScroll(for url: URL) -> Int {
        let map = UserDefaults.standard.dictionary(forKey: scrollKey) as? [String: Int] ?? [:]
        return map[url.path] ?? 0
    }

    private func storeScroll(_ y: Int, for url: URL) {
        var map = UserDefaults.standard.dictionary(forKey: scrollKey) as? [String: Int] ?? [:]
        map[url.path] = y
        UserDefaults.standard.set(map, forKey: scrollKey)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        applyFontSize()
        finishLaunchProgress()
        if let y = pendingScroll {
            pendingScroll = nil
            webView.evaluateJavaScript("window.scrollTo(0, \(Int(y)));")
        }
        if let toast = pendingToast {
            pendingToast = nil
            showToastToast(toast)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url,
           url.scheme != "about" {
            decisionHandler(.cancel)
            openLink(url)
            return
        }
        decisionHandler(.allow)
    }

    // MARK: - 链接

    private func openLink(_ url: URL) {
        let mdExt: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn", "text"]
        if url.isFileURL {
            if mdExt.contains(url.pathExtension.lowercased()) {
                open(url: url)
            } else {
                NSWorkspace.shared.open(url)
            }
            return
        }
        if let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
            NSWorkspace.shared.open(url)
        }
    }

    private func resolveRelative(_ href: String) -> URL? {
        guard let base = currentURL else { return nil }
        if href.hasPrefix("file://") { return URL(string: href) }
        if href.contains("://") { return URL(string: href) }
        let decoded = href.removingPercentEncoding ?? href
        return base.deletingLastPathComponent().appendingPathComponent(decoded).standardizedFileURL
    }

    // MARK: - 脚本消息

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }

        switch type {
        case "open":
            if let href = body["href"] as? String, !href.hasPrefix("#"),
               let url = resolveRelative(href) { openLink(url) }

        case "scroll":
            if let y = body["y"] as? Int, let url = currentURL { storeScroll(y, for: url) }

        case "format":
            if let ext = body["ext"] as? String { changeNewDocumentFormat(ext) }

        case "save":
            if let text = body["text"] as? String { saveText(text) }

        case "choose":
            if let idx = body["index"] as? Int { showEntry(idx) }

        case "copy":
            if let text = body["text"] as? String {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                showToast("已复制代码")
            }

        case "action":
            guard let name = body["name"] as? String else { return }
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            switch name {
            case "toc": toggleTOC(nil)
            case "fontUp": increaseFont(nil)
            case "fontDown": decreaseFont(nil)
            case "reload": reloadDocument(nil)
            case "open": openPanel()
            case "find": showFindBar(nil)
            case "editor": openInEditor(nil)
            default: break
            }

        default:
            break
        }
    }

    // MARK: - 查找

    @objc func showFindBar(_ sender: Any?) {
        guard let container = dropContainer else { return }
        if let bar = findBar {
            bar.isHidden = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                bar.animator().alphaValue = 1
            }
            window?.makeFirstResponder(bar.field)
            return
        }

        let bar = FindBar(frame: .zero)
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.onQuery = { [weak self] query, backwards in
            self?.find(query, backwards: backwards)
        }
        bar.onClose = { [weak self] in
            guard let self, let bar = self.findBar else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                bar.animator().alphaValue = 0
            } completionHandler: {
                bar.isHidden = true
            }
            self.window?.makeFirstResponder(nil)
        }
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: container.topAnchor, constant: 96),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -28),
        ])
        findBar = bar

        bar.alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            bar.animator().alphaValue = 1
        }
        window?.makeFirstResponder(bar.field)
    }

    @objc func findNext(_ sender: Any?) { find(findBar?.field.stringValue ?? "", backwards: false) }
    @objc func findPrevious(_ sender: Any?) { find(findBar?.field.stringValue ?? "", backwards: true) }

    private func find(_ query: String, backwards: Bool) {
        guard let view = webView else { return }
        guard !query.isEmpty else { findBar?.setCount(""); return }
        if #available(macOS 13.0, *) {
            let cfg = WKFindConfiguration()
            cfg.backwards = backwards
            cfg.wraps = true
            cfg.caseSensitive = false
            view.find(query, configuration: cfg) { result in
                self.findBar?.setCount(result.matchFound ? "找到" : "无结果")
            }
        }
    }

    // MARK: - 导出 PDF

    @objc func exportPDF(_ sender: Any?) {
        guard let view = webView, let url = currentURL else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + ".pdf"
        panel.allowedContentTypes = [.pdf]
        panel.begin { resp in
            guard resp == .OK, let dest = panel.url else { return }
            if #available(macOS 11.0, *) {
                let cfg = WKPDFConfiguration()
                view.createPDF(configuration: cfg) { result in
                    switch result {
                    case .success(let data):
                        do {
                            try data.write(to: dest)
                            self.showToast("已导出 PDF")
                        } catch {
                            self.showToast("导出失败")
                        }
                    case .failure:
                        self.showToast("导出失败")
                    }
                }
            }
        }
    }

    // MARK: - 轻提示

    private func showToast(_ text: String) {
        showToastToast(text)
    }

    private func showToastToast(_ text: String) {
        guard let view = webView else { return }
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        view.evaluateJavaScript("window.__md && window.__md.toast(\"\(escaped)\");")
    }

    // MARK: - 菜单动作

    @objc func openDocument(_ sender: Any?) { openPanel() }

    @objc func reloadDocument(_ sender: Any?) {
        pendingScroll = nil
        reload(preserveScroll: true)
    }

    @objc func openInEditor(_ sender: Any?) {
        guard let url = currentURL else { return }
        NSWorkspace.shared.open(url)
    }

    @objc func revealInFinder(_ sender: Any?) {
        guard let url = currentURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc func toggleFocus(_ sender: Any?) {
        webView?.evaluateJavaScript("document.body.classList.toggle('focus');") { _, _ in }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    @objc func toggleTOC(_ sender: Any?) {
        webView?.evaluateJavaScript("window.__md && window.__md.toggleToc();") { _, _ in }
    }

    @objc func increaseFont(_ sender: Any?) { fontSize = min(30, fontSize + 1) }
    @objc func decreaseFont(_ sender: Any?) { fontSize = max(11, fontSize - 1) }
    @objc func resetFont(_ sender: Any?) { fontSize = 16 }

    private func applyFontSize() {
        webView?.evaluateJavaScript("window.__md && window.__md.setFontSize(\(Int(fontSize)));") { _, _ in }
    }

    // MARK: - 最近打开菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.title == "最近打开" else { return }
        menu.removeAllItems()
        let list = UserDefaults.standard.stringArray(forKey: recentsKey) ?? []
        if list.isEmpty {
            let empty = menu.addItem(withTitle: "（暂无记录）", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            return
        }
        for path in list {
            let item = menu.addItem(withTitle: (path as NSString).lastPathComponent,
                                    action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = path
            item.toolTip = path
        }
        menu.addItem(.separator())
        let clear = menu.addItem(withTitle: "清除记录", action: #selector(clearRecents(_:)), keyEquivalent: "")
        clear.target = self
    }

    @objc private func openRecent(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        open(url: URL(fileURLWithPath: path))
    }

    @objc private func clearRecents(_ sender: Any?) {
        UserDefaults.standard.removeObject(forKey: recentsKey)
    }

    // MARK: - 窗口

    override func showWindow(_ sender: Any?) {
        window?.alphaValue = 0
        super.showWindow(sender)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.26
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window?.animator().alphaValue = 1
        }

        guard let container = dropContainer, !didPlayLaunch else { return }
        didPlayLaunch = true
        let progress = LaunchProgressView(frame: container.bounds)
        progress.autoresizingMask = [.width, .height]
        container.addSubview(progress, positioned: .above, relativeTo: nil)
        launchProgress = progress
        progress.start()

        // 兜底：极端情况下没等到 didFinish 也收起
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.finishLaunchProgress()
        }
    }

    private func finishLaunchProgress() {
        launchProgress?.finish()
        launchProgress = nil
    }

    func windowWillClose(_ notification: Notification) {
        stopWatching()
        webView?.loadHTMLString("", baseURL: nil)
        webView?.removeFromSuperview()
        webView = nil
    }
}

/// 弱引用代理，避免 WKUserContentController 强持有控制器
final class WeakScriptProxy: NSObject, WKScriptMessageHandler {
    static let shared = WeakScriptProxy()
    weak var owner: WKScriptMessageHandler?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.userContentController(userContentController, didReceive: message)
    }
}
