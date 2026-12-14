import Foundation
import CryptoKit
import Security

/// TGW 加密容器
/// - v2：多文件 + 元数据（JSON 清单 + 拼接数据），AES-256-GCM
/// - v1：旧的单文件容器，仍可打开（口令加密的旧文件不再支持）
/// 密钥：本机设备密钥（Application Support 下 0600 文件，进程内缓存），零钥匙串弹窗。
enum TgwCrypto {
    static let magicV1: [UInt8] = Array("TGW1".utf8)
    static let magicV2: [UInt8] = Array("TGW2".utf8)
    static let nonceLen = 12

    struct Entry {
        let name: String
        let size: Int
        let sha256: String
        let offset: Int
        var readonly: Bool = false
        var nodelete: Bool = false
    }

    struct Input {
        let name: String
        let data: Data
        var readonly: Bool = false
        var nodelete: Bool = false
        init(name: String, data: Data, readonly: Bool = false, nodelete: Bool = false) {
            self.name = name; self.data = data; self.readonly = readonly; self.nodelete = nodelete
        }
    }

    struct Vault {
        let version: Int
        let created: Date
        let note: String
        let kind: String
        let entries: [Entry]
        let payload: Data

        func data(for entry: Entry) -> Data {
            guard entry.offset + entry.size <= payload.count else { return Data() }
            return payload.subdata(in: entry.offset..<(entry.offset + entry.size))
        }
    }

    enum TgwError: LocalizedError {
        case badMagic, unsupportedVersion, truncated, badHeader
        case keyUnavailable, corrupt, legacyPassphraseFile
        var errorDescription: String? {
            switch self {
            case .badMagic: return "不是 TGW 文件"
            case .unsupportedVersion: return "不支持的 TGW 版本"
            case .truncated: return "文件不完整"
            case .badHeader: return "文件头损坏"
            case .keyUnavailable: return "无法读取本机密钥"
            case .corrupt: return "文件已损坏或被篡改"
            case .legacyPassphraseFile: return "该文件是旧版口令加密，当前版本不再支持口令"
            }
        }
    }

    // MARK: - 加密（v2）

    static func encrypt(files: [Input], note: String = "", kind: String = "file") -> Data {
        var payload = Data()
        var manifest: [[String: Any]] = []
        for f in files {
            let sha = SHA256.hash(data: f.data).map { String(format: "%02x", $0) }.joined()
            manifest.append(["name": f.name, "size": f.data.count, "sha256": sha,
                             "offset": payload.count, "ro": f.readonly, "nd": f.nodelete])
            payload.append(f.data)
        }
        let head: [String: Any] = [
            "created": Int(Date().timeIntervalSince1970),
            "note": note,
            "kind": kind,
            "files": manifest,
        ]
        let manifestData = (try? JSONSerialization.data(withJSONObject: head)) ?? Data("{}".utf8)

        var plain = Data()
        plain.append(contentsOf: Array("TGWM".utf8))
        plain.append(be32(UInt32(manifestData.count)))
        plain.append(manifestData)
        plain.append(payload)

        let nonce = AES.GCM.Nonce()
        let salt = randomBytes(16)
        var header = Data()
        header.append(contentsOf: magicV2)
        header.append(2)
        header.append(0)
        header.append(be32(0))
        header.append(salt)
        header.append(nonce.withUnsafeBytes { Data($0) })

        let key = deriveKey(salt: salt)
        guard let sealed = try? AES.GCM.seal(plain, using: key, nonce: nonce, authenticating: header) else {
            return Data()
        }
        var out = header
        out.append(sealed.ciphertext)
        out.append(sealed.tag)
        return out
    }

    // MARK: - 解密（v1 / v2）

    static func decrypt(_ data: Data) throws -> Vault {
        let b = [UInt8](data)
        guard b.count >= 4 else { throw TgwError.truncated }
        let magic = Array(b[0..<4])
        if magic == magicV2 { return try decryptV2(b) }
        if magic == magicV1 { return try decryptV1(b) }
        throw TgwError.badMagic
    }

    static func isImageName(_ name: String) -> Bool {
        ["png", "jpg", "jpeg", "webp", "svg"].contains((name as NSString).pathExtension.lowercased())
    }

    static func mime(for name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        default: return "application/octet-stream"
        }
    }

    private static func decryptV2(_ b: [UInt8]) throws -> Vault {
        guard b.count >= 4 + 2 + 4 + 16 + 12 + 16 else { throw TgwError.truncated }
        let salt = Data(b[10..<26])
        let nonce = Data(b[26..<38])
        let header = Data(b[0..<38])
        let body = Data(b[38..<b.count])
        let ct = body.prefix(body.count - 16), tag = body.suffix(16)

        let key = deriveKey(salt: salt)
        let plain: Data
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce), ciphertext: ct, tag: tag)
            plain = try AES.GCM.open(box, using: key, authenticating: header)
        } catch { throw TgwError.corrupt }

        guard plain.count >= 8, Array(plain.prefix(4)) == Array("TGWM".utf8) else { throw TgwError.badHeader }
        let mlen = Int(plain.subdata(in: 4..<8).withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
        guard plain.count >= 8 + mlen else { throw TgwError.badHeader }
        let manifestData = plain.subdata(in: 8..<(8 + mlen))
        let payload = plain.subdata(in: (8 + mlen)..<plain.count)
        guard let obj = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
              let files = obj["files"] as? [[String: Any]] else { throw TgwError.badHeader }

        let entries: [Entry] = files.compactMap { f in
            guard let name = f["name"] as? String, let size = f["size"] as? Int,
                  let sha = f["sha256"] as? String, let offset = f["offset"] as? Int else { return nil }
            return Entry(name: name, size: size, sha256: sha, offset: offset,
                         readonly: (f["ro"] as? Bool) ?? false,
                         nodelete: (f["nd"] as? Bool) ?? false)
        }
        let created = Date(timeIntervalSince1970: (obj["created"] as? Double) ?? 0)
        return Vault(version: 2, created: created, note: (obj["note"] as? String) ?? "",
                      kind: (obj["kind"] as? String) ?? "file",
                      entries: entries, payload: payload)
    }

    private static func decryptV1(_ b: [UInt8]) throws -> Vault {
        guard b.count >= 40 else { throw TgwError.truncated }
        guard b[4] == 1 else { throw TgwError.unsupportedVersion }
        let flags = b[5]
        if flags & 1 != 0 { throw TgwError.legacyPassphraseFile }
        let salt = Data(b[10..<26])
        let nonce = Data(b[26..<38])
        let nameLen = Int(b[38]) << 8 | Int(b[39])
        guard b.count >= 40 + nameLen + 8 else { throw TgwError.truncated }
        let name = String(decoding: b[40..<(40 + nameLen)], as: UTF8.self)
        let headerLen = 40 + nameLen + 8
        let header = Data(b[0..<headerLen])
        let body = Data(b[headerLen..<b.count])
        guard body.count >= 16 else { throw TgwError.truncated }
        let ct = body.prefix(body.count - 16), tag = body.suffix(16)

        let key = deriveKey(salt: salt)
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce), ciphertext: ct, tag: tag)
            let plain = try AES.GCM.open(box, using: key, authenticating: header)
            let sha = SHA256.hash(data: plain).map { String(format: "%02x", $0) }.joined()
            let entry = Entry(name: name, size: plain.count, sha256: sha, offset: 0)
            return Vault(version: 1, created: Date(timeIntervalSince1970: 0), note: "",
                         kind: "file", entries: [entry], payload: plain)
        } catch { throw TgwError.corrupt }
    }

    // MARK: - 设备密钥（文件型，0600，进程内缓存，零弹窗）

    private static var cachedKey: SymmetricKey?
    private static let keyLock = NSLock()

    private static var keyDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("app.tengwar.reader", isDirectory: true)
    }

    private static var keyFile: URL { keyDirectory.appendingPathComponent("device.key") }

    private static func deviceKey() -> SymmetricKey? {
        keyLock.lock(); defer { keyLock.unlock() }
        if let k = cachedKey { return k }

        let fm = FileManager.default
        if let d = try? Data(contentsOf: keyFile), d.count == 32 {
            let k = SymmetricKey(data: d)
            cachedKey = k
            return k
        }
        let fresh = randomBytes(32)
        writeKeyFile(fresh)
        let k = SymmetricKey(data: fresh)
        cachedKey = k
        return k
    }

    private static func writeKeyFile(_ data: Data) {
        let fm = FileManager.default
        try? fm.createDirectory(at: keyDirectory, withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        try? data.write(to: keyFile, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)
    }

    static func deriveKey(salt: Data) -> SymmetricKey {
        guard let device = deviceKey() else { return SymmetricKey(size: .bits256) }
        let ikm = device.withUnsafeBytes { Data($0) }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikm),
                                      salt: salt, info: Data("tgw-v1".utf8), outputByteCount: 32)
    }

    // MARK: - 工具

    private static func randomBytes(_ n: Int) -> Data {
        var d = Data(count: n)
        _ = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) }
        return d
    }
    private static func be32(_ v: UInt32) -> Data {
        var be = v.bigEndian
        return Data(bytes: &be, count: 4)
    }
}
