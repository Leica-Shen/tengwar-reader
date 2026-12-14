import Foundation

/// 命令行：
///   --pack <文件> [--out x.tgw] [--note 备注]
///   --unpack <x.tgw> [--out 目录/文件]
///   --list <x.tgw>
enum TgwCLI {
    static func handle(_ argv: [String]) -> Bool {
        let modes = ["--pack", "--unpack", "--list"]
        guard let mode = argv.first(where: { modes.contains($0) }) else { return false }
        func value(_ flag: String) -> String? {
            guard let i = argv.firstIndex(of: flag), i + 1 < argv.count else { return nil }
            return argv[i + 1]
        }
        guard let inputPath = value(mode) else { return false }
        let inputURL = URL(fileURLWithPath: inputPath)

        // --pack 支持一次打包多个文件：--pack a.md b.csv --out vault.tgw
        if mode == "--pack" {
            guard let idx = argv.firstIndex(of: "--pack") else { return false }
            var inputs: [URL] = []
            var i = idx + 1
            while i < argv.count, !argv[i].hasPrefix("--") { inputs.append(URL(fileURLWithPath: argv[i])); i += 1 }
            guard !inputs.isEmpty else { return false }
            let allRO = argv.contains("--readonly")
            let allND = argv.contains("--nodelete")
            var files: [TgwCrypto.Input] = []
            for u in inputs {
                guard let d = try? Data(contentsOf: u) else {
                    FileHandle.standardError.write("读取失败: \(u.path)\n".data(using: .utf8)!); exit(2)
                }
                files.append(TgwCrypto.Input(name: u.lastPathComponent, data: d,
                                             readonly: allRO, nodelete: allND))
            }
            let outURL = value("--out").map { URL(fileURLWithPath: $0) }
                ?? inputs[0].deletingPathExtension().appendingPathExtension("tgw")
            let asImage = argv.contains("--image")
            let sealed = TgwCrypto.encrypt(files: files, note: value("--note") ?? "",
                                           kind: asImage ? "image" : "file")
            guard !sealed.isEmpty else { exit(3) }
            do { try sealed.write(to: outURL) } catch { exit(4) }
            print("已加密 \(files.count) 个\(asImage ? "图片" : "文件") -> \(outURL.path)  (\(sealed.count) bytes)")
            exit(0)
        }

        switch mode {
        case "--pack":
            guard let data = try? Data(contentsOf: inputURL) else {
                FileHandle.standardError.write("读取失败: \(inputPath)\n".data(using: .utf8)!); exit(2)
            }
            let outURL = value("--out").map { URL(fileURLWithPath: $0) }
                ?? inputURL.deletingPathExtension().appendingPathExtension("tgw")
            let sealed = TgwCrypto.encrypt(files: [TgwCrypto.Input(name: inputURL.lastPathComponent, data: data)],
                                           note: value("--note") ?? "")
            guard !sealed.isEmpty else {
                FileHandle.standardError.write("加密失败\n".data(using: .utf8)!); exit(3)
            }
            do { try sealed.write(to: outURL) } catch {
                FileHandle.standardError.write("写入失败: \(error)\n".data(using: .utf8)!); exit(4)
            }
            print("已加密 -> \(outURL.path)  (\(sealed.count) bytes)")
            exit(0)

        case "--list":
            guard let data = try? Data(contentsOf: inputURL) else { exit(2) }
            do {
                let v = try TgwCrypto.decrypt(data)
                print("TGW v\(v.version) · \(v.entries.count) 个文件 · 备注: \(v.note)")
                for e in v.entries {
                    let flags = (e.readonly ? " [只读]" : "") + (e.nodelete ? " [不可删]" : "")
                    print("  \(e.name)\t\(e.size) B\t\(e.sha256.prefix(12))\(flags)")
                }
                exit(0)
            } catch {
                FileHandle.standardError.write("读取失败: \(error.localizedDescription)\n".data(using: .utf8)!); exit(5)
            }

        default: // --unpack
            guard let data = try? Data(contentsOf: inputURL) else { exit(2) }
            do {
                let v = try TgwCrypto.decrypt(data)
                if let out = value("--out") {
                    let dest = URL(fileURLWithPath: out)
                    if v.entries.count == 1 {
                        try v.data(for: v.entries[0]).write(to: dest)
                        print("已解密 -> \(dest.path)")
                    } else {
                        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
                        for e in v.entries {
                            let safeName = (e.name as NSString).lastPathComponent
                            try v.data(for: e).write(to: dest.appendingPathComponent(safeName))
                        }
                        print("已解密 \(v.entries.count) 个文件 -> \(dest.path)")
                    }
                } else {
                    for e in v.entries {
                        let safeName = (e.name as NSString).lastPathComponent
                        try v.data(for: e).write(to: inputURL.deletingLastPathComponent().appendingPathComponent(safeName))
                    }
                    print("已解密 \(v.entries.count) 个文件到 \(inputURL.deletingLastPathComponent().path)")
                }
                exit(0)
            } catch {
                FileHandle.standardError.write("解密失败: \(error.localizedDescription)\n".data(using: .utf8)!); exit(5)
            }
        }
    }
}
