import Foundation

/// 命令行：--pack <输入> [--out <输出>] [--pass <口令>] / --unpack <输入.tgw> [--out <输出>] [--pass <口令>]
enum TgwCLI {
    static func handle(_ argv: [String]) -> Bool {
        guard let mode = argv.first(where: { $0 == "--pack" || $0 == "--unpack" }) else { return false }
        func value(_ flag: String) -> String? {
            guard let i = argv.firstIndex(of: flag), i + 1 < argv.count else { return nil }
            return argv[i + 1]
        }
        guard let inputPath = value(mode) else { return false }
        let inputURL = URL(fileURLWithPath: inputPath)
        let pass = value("--pass")

        if mode == "--pack" {
            guard let data = try? Data(contentsOf: inputURL) else {
                FileHandle.standardError.write("读取失败: \(inputPath)\n".data(using: .utf8)!); exit(2)
            }
            let outURL = value("--out").map { URL(fileURLWithPath: $0) }
                ?? inputURL.deletingPathExtension().appendingPathExtension("tgw")
            let sealed = TgwCrypto.encrypt(data, name: inputURL.lastPathComponent, passphrase: pass)
            guard !sealed.isEmpty else {
                FileHandle.standardError.write("加密失败\n".data(using: .utf8)!); exit(3)
            }
            do { try sealed.write(to: outURL) } catch {
                FileHandle.standardError.write("写入失败: \(error)\n".data(using: .utf8)!); exit(4)
            }
            print("已加密 -> \(outURL.path)  (\(sealed.count) bytes)")
            exit(0)
        } else {
            guard let data = try? Data(contentsOf: inputURL) else {
                FileHandle.standardError.write("读取失败\n".data(using: .utf8)!); exit(2)
            }
            do {
                let (name, plain) = try TgwCrypto.decrypt(data, passphrase: pass)
                let outURL = value("--out").map { URL(fileURLWithPath: $0) }
                    ?? inputURL.deletingLastPathComponent().appendingPathComponent(name)
                try plain.write(to: outURL)
                print("已解密 -> \(outURL.path)  (\(plain.count) bytes)")
                exit(0)
            } catch {
                FileHandle.standardError.write("解密失败: \(error.localizedDescription)\n".data(using: .utf8)!); exit(5)
            }
        }
    }
}
