import Foundation
import CryptoKit
import CommonCrypto
import Security

/// TGW1 文件格式：设备密钥（本机钥匙串，仅本机） + 可选口令（PBKDF2 60 万轮） → HKDF → AES-256-GCM
/// 头部为认证附加数据（AAD），任何位被改动都会解封失败。
enum TgwCrypto {
    static let magic: [UInt8] = Array("TGW1".utf8)
    static let version: UInt8 = 1
    static let pbkdfIterations: UInt32 = 600_000
    static let saltLen = 16
    static let nonceLen = 12

    struct Header {
        var flags: UInt8
        var iterations: UInt32
        var salt: Data
        var nonce: Data
        var name: String
        var plainSize: UInt64
        var raw: Data
    }

    enum TgwError: LocalizedError {
        case badMagic, unsupportedVersion, truncated, badHeader
        case keyUnavailable, wrongPassphrase, corrupt
        var errorDescription: String? {
            switch self {
            case .badMagic: return "不是 TGW 文件"
            case .unsupportedVersion: return "不支持的 TGW 版本"
            case .truncated: return "文件不完整"
            case .badHeader: return "文件头损坏"
            case .keyUnavailable: return "无法读取本机密钥"
            case .wrongPassphrase: return "口令不正确或文件已被改动"
            case .corrupt: return "文件已损坏或被篡改"
            }
        }
    }

    // MARK: - 公开接口

    static func encrypt(_ plain: Data, name: String, passphrase: String?) -> Data {
        var salt = Data(count: saltLen)
        _ = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, saltLen, $0.baseAddress!) }
        let nonceData = AES.GCM.Nonce()
        let hasPass = !(passphrase ?? "").isEmpty
        let iterations = hasPass ? pbkdfIterations : 0

        let nameData = Data(name.utf8)
        var body = Data()
        body.append(contentsOf: magic)
        body.append(version)
        body.append(hasPass ? 1 : 0)
        body.append(be32(iterations))
        body.append(salt)
        body.append(nonceData.withUnsafeBytes { Data($0) })
        body.append(be16(UInt16(min(nameData.count, 65535))))
        body.append(nameData.prefix(65535))
        body.append(be64(UInt64(plain.count)))

        let key = deriveKey(salt: salt, iterations: iterations, passphrase: hasPass ? passphrase! : nil)
        guard let sealed = try? AES.GCM.seal(plain, using: key, nonce: nonceData, authenticating: body) else {
            return Data()
        }
        body.append(sealed.ciphertext)
        body.append(sealed.tag)
        return body
    }

    static func decrypt(_ data: Data, passphrase: String?) throws -> (name: String, plain: Data) {
        let header = try parseHeader(data)
        let key = deriveKey(salt: header.salt, iterations: header.iterations,
                            passphrase: (header.flags & 1) != 0 ? passphrase : nil)
        let payload = data.dropFirst(header.raw.count)
        guard payload.count >= 16 else { throw TgwError.truncated }
        let ct = payload.prefix(payload.count - 16)
        let tag = payload.suffix(16)
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: header.nonce),
                                            ciphertext: ct, tag: tag)
            let plain = try AES.GCM.open(box, using: key, authenticating: header.raw)
            return (header.name, plain)
        } catch {
            throw (header.flags & 1) != 0 ? TgwError.wrongPassphrase : TgwError.corrupt
        }
    }

    static func needsPassphrase(_ data: Data) -> Bool {
        (try? parseHeader(data)).map { ($0.flags & 1) != 0 } ?? false
    }

    // MARK: - 解析

    private static func parseHeader(_ data: Data) throws -> Header {
        let b = [UInt8](data)
        guard b.count >= 40 else { throw TgwError.truncated }
        guard Array(b[0..<4]) == magic else { throw TgwError.badMagic }
        guard b[4] == version else { throw TgwError.unsupportedVersion }
        let flags = b[5]
        let iterations = read32(b, 6)
        let salt = Data(b[10..<26])
        let nonce = Data(b[26..<38])
        let nameLen = Int(b[38]) << 8 | Int(b[39])
        guard b.count >= 40 + nameLen + 8 else { throw TgwError.truncated }
        let name = String(decoding: b[40..<(40 + nameLen)], as: UTF8.self)
        let size = read64(b, 40 + nameLen)
        let headerLen = 40 + nameLen + 8
        return Header(flags: flags, iterations: iterations, salt: salt, nonce: nonce,
                      name: name, plainSize: size, raw: Data(b[0..<headerLen]))
    }

    // MARK: - 密钥

    /// 设备密钥：随机 32 字节，存本机钥匙串，ThisDeviceOnly
    private static func deviceKey() -> SymmetricKey? {
        let service = "app.tengwar.reader"
        let account = "tgw-device-key"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let d = item as? Data, d.count == 32 {
            return SymmetricKey(data: d)
        }
        var fresh = Data(count: 32)
        let rc = fresh.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard rc == errSecSuccess else { return nil }
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: fresh,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return nil }
        return SymmetricKey(data: fresh)
    }

    private static func deriveKey(salt: Data, iterations: UInt32, passphrase: String?) -> SymmetricKey {
        guard let device = deviceKey() else { return SymmetricKey(size: .bits256) }
        var ikm = device.withUnsafeBytes { Data($0) }

        if let passphrase, !passphrase.isEmpty {
            var derived = Data(count: 32)
            let pw = Array(passphrase.utf8).map { Int8(bitPattern: $0) }
            let rc = derived.withUnsafeMutableBytes { out in
                salt.withUnsafeBytes { saltPtr in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pw, pw.count,
                                         saltPtr.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                         CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations,
                                         out.bindMemory(to: UInt8.self).baseAddress, 32)
                }
            }
            guard rc == kCCSuccess else { return SymmetricKey(size: .bits256) }
            ikm.append(derived)
        }

        let hkdf = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikm),
                                          salt: salt, info: Data("tgw-v1".utf8), outputByteCount: 32)
        return hkdf
    }

    // MARK: - 字节工具

    private static func be32(_ v: UInt32) -> Data {
        var be = v.bigEndian
        return Data(bytes: &be, count: 4)
    }
    private static func be16(_ v: UInt16) -> Data {
        var be = v.bigEndian
        return Data(bytes: &be, count: 2)
    }
    private static func be64(_ v: UInt64) -> Data {
        var be = v.bigEndian
        return Data(bytes: &be, count: 8)
    }
    private static func read32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) << 24 | UInt32(b[o+1]) << 16 | UInt32(b[o+2]) << 8 | UInt32(b[o+3])
    }
    private static func read64(_ b: [UInt8], _ o: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<8 { v = v << 8 | UInt64(b[o+i]) }
        return v
    }
}
