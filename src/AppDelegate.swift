import AppKit
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: ViewerWindowController?
    private var pendingURL: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let ctrl = ViewerWindowController()
        controller = ctrl
        buildMenu(for: ctrl)
        ctrl.showWindow(nil)
        ctrl.window?.makeKeyAndOrderFront(nil)
        if let u = pendingURL {
            ctrl.open(url: u)
            pendingURL = nil
        } else {
            // 编辑器优先：启动即进入新文档
            ctrl.newDocument(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        guard let ctrl = controller else {
            pendingURL = urls.first
            sender.reply(toOpenOrPrint: .success)
            return
        }
        if let first = urls.first { ctrl.open(url: first) }
        ctrl.showWindow(nil)
        ctrl.window?.makeKeyAndOrderFront(nil)
        sender.reply(toOpenOrPrint: .success)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: - 菜单

    private func buildMenu(for ctrl: ViewerWindowController) {
        let mainMenu = NSMenu()

        // 应用菜单
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 Tengwar Reader", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 Tengwar Reader", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "显示全部", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 Tengwar Reader", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // 文件
        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: "文件")
        let newItem = add(fileMenu, "新建", #selector(ViewerWindowController.newDocument(_:)), "n", ctrl)
        let newMenu = NSMenu(title: "新建")
        add(newMenu, "Markdown 文档", #selector(ViewerWindowController.newMarkdown(_:)), "", ctrl)
        add(newMenu, "纯文本文档", #selector(ViewerWindowController.newPlainText(_:)), "", ctrl)
        add(newMenu, "CSV 表格", #selector(ViewerWindowController.newCSV(_:)), "", ctrl)
        add(newMenu, "TSV 表格", #selector(ViewerWindowController.newTSV(_:)), "", ctrl)
        add(newMenu, "TGW 加密文档", #selector(ViewerWindowController.newTGW(_:)), "", ctrl)
        newItem.submenu = newMenu
        add(fileMenu, "打开…", #selector(ViewerWindowController.openDocument(_:)), "o", ctrl)
        add(fileMenu, "保存", #selector(ViewerWindowController.saveDocument(_:)), "s", ctrl)
        add(fileMenu, "编辑 / 预览", #selector(ViewerWindowController.toggleEdit(_:)), "e", ctrl)
        add(fileMenu, "重新载入", #selector(ViewerWindowController.reloadDocument(_:)), "r", ctrl)

        let recentItem = fileMenu.addItem(withTitle: "最近打开", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: "最近打开")
        recentMenu.delegate = ctrl
        recentItem.submenu = recentMenu

        fileMenu.addItem(.separator())
        add(fileMenu, "加密为 .tgw…", #selector(ViewerWindowController.encryptToTGW(_:)), "", ctrl)
        add(fileMenu, "加密图片为 .tgwp…", #selector(ViewerWindowController.encryptImagesToTGWP(_:)), "", ctrl)
        add(fileMenu, "导出解密副本…", #selector(ViewerWindowController.exportDecrypted(_:)), "", ctrl)
        add(fileMenu, "返回档案列表", #selector(ViewerWindowController.backToVault(_:)), "[", ctrl)
        add(fileMenu, "从档案包移除当前条目", #selector(ViewerWindowController.deleteCurrentEntry(_:)), "", ctrl)
        let export = add(fileMenu, "导出 PDF…", #selector(ViewerWindowController.exportPDF(_:)), "e", ctrl)
        export.keyEquivalentModifierMask = [.command, .shift]
        add(fileMenu, "用默认程序打开", #selector(ViewerWindowController.openInEditor(_:)), "", ctrl).keyEquivalentModifierMask = [.command, .option]
        add(fileMenu, "在 Finder 中显示", #selector(ViewerWindowController.revealInFinder(_:)), "", ctrl).keyEquivalentModifierMask = [.command, .option, .shift]
        fileMenu.addItem(.separator())
        let close = fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        close.target = nil
        fileItem.submenu = fileMenu

        // 编辑
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        add(editMenu, "查找…", #selector(ViewerWindowController.showFindBar(_:)), "f", ctrl)
        add(editMenu, "查找下一个", #selector(ViewerWindowController.findNext(_:)), "g", ctrl)
        add(editMenu, "查找上一个", #selector(ViewerWindowController.findPrevious(_:)), "g", ctrl).keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        // 显示
        let viewItem = NSMenuItem()
        mainMenu.addItem(viewItem)
        let viewMenu = NSMenu(title: "显示")
        let toc = add(viewMenu, "切换目录", #selector(ViewerWindowController.toggleTOC(_:)), "t", ctrl)
        toc.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(.separator())
        let focus = add(viewMenu, "专注阅读", #selector(ViewerWindowController.toggleFocus(_:)), "f", ctrl)
        focus.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(.separator())
        add(viewMenu, "放大", #selector(ViewerWindowController.increaseFont(_:)), "+", ctrl)
        add(viewMenu, "缩小", #selector(ViewerWindowController.decreaseFont(_:)), "-", ctrl)
        add(viewMenu, "实际大小", #selector(ViewerWindowController.resetFont(_:)), "0", ctrl)
        viewMenu.addItem(.separator())

        let themeItem = viewMenu.addItem(withTitle: "外观", action: nil, keyEquivalent: "")
        let themeMenu = NSMenu(title: "外观")
        add(themeMenu, "跟随系统", #selector(ViewerWindowController.setThemeSystem(_:)), "", ctrl)
        add(themeMenu, "浅色", #selector(ViewerWindowController.setThemeLight(_:)), "", ctrl)
        add(themeMenu, "深色", #selector(ViewerWindowController.setThemeDark(_:)), "", ctrl)
        themeItem.submenu = themeMenu
        viewItem.submenu = viewMenu

        // 窗口
        let winItem = NSMenuItem()
        mainMenu.addItem(winItem)
        let winMenu = NSMenu(title: "窗口")
        winMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenu.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        winItem.submenu = winMenu
        NSApp.windowsMenu = winMenu

        NSApp.mainMenu = mainMenu
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String, _ target: AnyObject) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }
}
