import AppKit
import Darwin

setvbuf(stdout, nil, _IONBF, 0)

let argv = CommandLine.arguments

// 命令行加解密模式（不启动界面）
if argv.contains("--pack") || argv.contains("--unpack") || argv.contains("--list") {
    _ = TgwCLI.handle(argv)
}

#if !RELEASE
if let idx = argv.firstIndex(of: "--snapshot"), argv.count >= idx + 3 {
    let md = argv[idx + 1]
    let out = argv[idx + 2]
    let w = (argv.count >= idx + 5 ? Double(argv[idx + 3]) : nil) ?? 1100
    let h = (argv.count >= idx + 5 ? Double(argv[idx + 4]) : nil) ?? 1400
    let dark = argv.contains("--dark")
    SnapshotRunner.run(markdownPath: md, outputPath: out, width: CGFloat(w), height: CGFloat(h), dark: dark)
}

if let idx = argv.firstIndex(of: "--eval"), argv.count >= idx + 3 {
    EvalRunner.run(markdownPath: argv[idx + 1], expr: argv[idx + 2])
}
#endif

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.setActivationPolicy(.regular)
app.run()
