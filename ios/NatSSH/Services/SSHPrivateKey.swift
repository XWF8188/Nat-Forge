import Foundation
import CryptoKit
import CommonCrypto
import NIOCore
import NIOSSH
import BigInt

/// SSH 登录凭据。密码与私钥可以同时保存；顺序由服务器的 authPriority 决定，
/// 第一种方式被服务器拒绝后，SSHService 会自动尝试下一种。
struct SSHCredentials {
    var password: String?
    var privateKey: String?
    var privateKeyPassphrase: String?
    var priority: SSHAuthPriority = .privateKeyFirst

    var orderedKinds: [SSHAuthKind] {
        SSHAuthOrder.orderedKinds(
            priority: priority,
            hasPassword: !(password ?? "").isEmpty,
            hasPrivateKey: !(privateKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }
}

enum SSHAuthKind: String, Equatable {
    case privateKey
    case password

    var displayName: String {
        switch self {
        case .privateKey: return L10n.c("svc.authPrivateKey")
        case .password: return L10n.c("svc.authPassword")
        }
    }
}

enum SSHAuthOrder {
    static func orderedKinds(priority: SSHAuthPriority,
                             hasPassword: Bool,
                             hasPrivateKey: Bool) -> [SSHAuthKind] {
        let preferred: [SSHAuthKind] = priority == .privateKeyFirst
            ? [.privateKey, .password]
            : [.password, .privateKey]
        return preferred.filter { kind in
            kind == .password ? hasPassword : hasPrivateKey
        }
    }
}

struct SSHCredentialError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// 私钥解析错误。文案只说问题类别，绝不回显私钥或口令内容。
enum SSHPrivateKeyError: Error, LocalizedError, Equatable {
    case empty
    case unsupportedPEM
    case invalidFormat
    case unsupportedKeyType(String)
    case unsupportedCipher(String)
    case unsupportedKDF(String)
    case passphraseRequired
    case incorrectPassphraseOrCorrupt
    case roundsTooHigh(Int)
    case publicKeyMismatch

    var errorDescription: String? {
        switch self {
        case .empty:
            return L10n.c("svc.keyEmpty")
        case .unsupportedPEM:
            return L10n.c("svc.keyPEM")
        case .invalidFormat:
            return L10n.c("svc.keyInvalid")
        case .unsupportedKeyType(let type):
            return L10n.cf("svc.keyUnsupportedType", type)
        case .unsupportedCipher(let cipher):
            return L10n.cf("svc.keyUnsupportedCipher", cipher)
        case .unsupportedKDF(let kdf):
            return L10n.cf("svc.keyUnsupportedKDF", kdf)
        case .passphraseRequired:
            return L10n.c("svc.keyPassphraseRequired")
        case .incorrectPassphraseOrCorrupt:
            return L10n.c("svc.keyPassphraseWrong")
        case .roundsTooHigh(let rounds):
            return L10n.cf("svc.keyRoundsTooHigh", rounds)
        case .publicKeyMismatch:
            return L10n.c("svc.keyPublicMismatch")
        }
    }
}

struct SSHPrivateKeyInfo: Equatable {
    let kind: String
    let isEncrypted: Bool
}

/// OpenSSH 私钥解析与解密。
///
/// Citadel 只解析 Ed25519/RSA，且其 RSA 认证签名是已被现代 OpenSSH 默认拒绝的
/// ssh-rsa(SHA-1)。这里自行解析 openssh-key-v1：bcrypt_pbkdf + AES-CTR/CBC 解密，
/// Ed25519/ECDSA 交给 CryptoKit，RSA 用 rsa-sha2-256 签名。
/// 解析结果只缓存在内存中，避免状态探测每轮轮询重复跑 bcrypt。
enum SSHPrivateKeyParser {
    struct Parsed {
        let info: SSHPrivateKeyInfo
        let nioKey: NIOSSHPrivateKey
    }

    private static let cacheLock = NSLock()
    private static var cache: [String: Parsed] = [:]

    static func inspect(privateKey: String, passphrase: String?) throws -> SSHPrivateKeyInfo {
        try parse(privateKey: privateKey, passphrase: passphrase).info
    }

    static func parse(privateKey: String, passphrase: String?) throws -> Parsed {
        let normalized = normalize(privateKey)
        guard !normalized.isEmpty else { throw SSHPrivateKeyError.empty }
        let cacheKey = cacheDigest(privateKey: normalized, passphrase: passphrase ?? "")
        cacheLock.lock()
        let cached = cache[cacheKey]
        cacheLock.unlock()
        if let cached { return cached }

        let parsed = try parseUncached(privateKey: normalized, passphrase: passphrase)
        cacheLock.lock()
        // 只保留少量最近解析结果，避免编辑多台服务器时私钥材料在内存里堆积。
        if cache.count >= 8 { cache.removeAll() }
        cache[cacheKey] = parsed
        cacheLock.unlock()
        return parsed
    }

    static func clearCache() {
        cacheLock.lock()
        cache.removeAll()
        cacheLock.unlock()
    }

    private static func cacheDigest(privateKey: String, passphrase: String) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(privateKey.utf8))
        hasher.update(data: Data([0]))
        hasher.update(data: Data(passphrase.utf8))
        return Data(hasher.finalize()).base64EncodedString()
    }

    private static func normalize(_ privateKey: String) -> String {
        privateKey
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseUncached(privateKey: String, passphrase: String?) throws -> Parsed {
        if privateKey.contains("BEGIN RSA PRIVATE KEY")
            || privateKey.contains("BEGIN EC PRIVATE KEY")
            || privateKey.contains("BEGIN PRIVATE KEY")
            || privateKey.contains("BEGIN ENCRYPTED PRIVATE KEY") {
            throw SSHPrivateKeyError.unsupportedPEM
        }
        guard privateKey.hasPrefix("-----BEGIN OPENSSH PRIVATE KEY-----"),
              privateKey.hasSuffix("-----END OPENSSH PRIVATE KEY-----") else {
            throw SSHPrivateKeyError.invalidFormat
        }
        let base64 = privateKey
            .replacingOccurrences(of: "-----BEGIN OPENSSH PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----END OPENSSH PRIVATE KEY-----", with: "")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard let data = Data(base64Encoded: base64) else {
            throw SSHPrivateKeyError.invalidFormat
        }

        var reader = SSHWireReader(data: data)
        guard reader.readBytes(count: 15) == Array("openssh-key-v1\0".utf8),
              let cipherName = reader.readString(),
              let kdfName = reader.readString(),
              let kdfOptions = reader.readData(),
              let keyCount = reader.readUInt32(),
              keyCount == 1,
              let publicBlob = reader.readData(),
              var privateBlob = reader.readData(),
              reader.isAtEnd else {
            throw SSHPrivateKeyError.invalidFormat
        }

        let isEncrypted = cipherName != "none"
        if isEncrypted {
            guard let passphrase, !passphrase.isEmpty else {
                throw SSHPrivateKeyError.passphraseRequired
            }
            privateBlob = try decrypt(
                privateBlob,
                cipherName: cipherName,
                kdfName: kdfName,
                kdfOptions: kdfOptions,
                passphrase: passphrase
            )
        } else {
            guard kdfName == "none", kdfOptions.isEmpty else {
                throw SSHPrivateKeyError.invalidFormat
            }
        }

        var privateReader = SSHWireReader(data: privateBlob)
        guard let check0 = privateReader.readUInt32(),
              let check1 = privateReader.readUInt32() else {
            throw SSHPrivateKeyError.invalidFormat
        }
        guard check0 == check1 else {
            throw isEncrypted
                ? SSHPrivateKeyError.incorrectPassphraseOrCorrupt
                : SSHPrivateKeyError.invalidFormat
        }
        guard let keyType = privateReader.readString() else {
            throw SSHPrivateKeyError.invalidFormat
        }

        let parsed: Parsed
        switch keyType {
        case "ssh-ed25519":
            parsed = try parseEd25519(reader: &privateReader, publicBlob: publicBlob, isEncrypted: isEncrypted)
        case "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521":
            parsed = try parseECDSA(keyType: keyType, reader: &privateReader,
                                    publicBlob: publicBlob, isEncrypted: isEncrypted)
        case "ssh-rsa":
            parsed = try parseRSA(reader: &privateReader, publicBlob: publicBlob, isEncrypted: isEncrypted)
        default:
            throw SSHPrivateKeyError.unsupportedKeyType(keyType)
        }

        guard privateReader.readString() != nil else {
            throw SSHPrivateKeyError.invalidFormat
        }
        try validatePadding(reader: &privateReader, blockSize: isEncrypted ? 16 : 8)
        return parsed
    }

    private static func validatePadding(reader: inout SSHWireReader, blockSize: Int) throws {
        let padding = reader.remainingBytes
        guard padding.count < blockSize else { throw SSHPrivateKeyError.invalidFormat }
        for (index, byte) in padding.enumerated() where byte != UInt8(index + 1) {
            throw SSHPrivateKeyError.invalidFormat
        }
    }

    private static func parseEd25519(reader: inout SSHWireReader,
                                     publicBlob: Data,
                                     isEncrypted: Bool) throws -> Parsed {
        guard let publicKey = reader.readData(),
              let privateAndPublic = reader.readData(),
              privateAndPublic.count == 64 else {
            throw SSHPrivateKeyError.invalidFormat
        }
        let seed = Data(privateAndPublic.prefix(32))
        let embeddedPublic = Data(privateAndPublic.suffix(32))
        guard embeddedPublic == publicKey else { throw SSHPrivateKeyError.publicKeyMismatch }
        let key: Curve25519.Signing.PrivateKey
        do {
            key = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
        } catch {
            throw SSHPrivateKeyError.invalidFormat
        }
        guard key.publicKey.rawRepresentation == publicKey else {
            throw SSHPrivateKeyError.publicKeyMismatch
        }
        try validatePublicBlob(publicBlob, keyType: "ssh-ed25519", fields: [publicKey])
        return Parsed(
            info: SSHPrivateKeyInfo(kind: "Ed25519", isEncrypted: isEncrypted),
            nioKey: NIOSSHPrivateKey(ed25519Key: key)
        )
    }

    private static func parseECDSA(keyType: String,
                                   reader: inout SSHWireReader,
                                   publicBlob: Data,
                                   isEncrypted: Bool) throws -> Parsed {
        guard let curve = reader.readString(),
              let publicPoint = reader.readData(),
              let scalarData = reader.readData() else {
            throw SSHPrivateKeyError.invalidFormat
        }
        let scalar = normalizedScalar(scalarData)
        let info = SSHPrivateKeyInfo(kind: keyType.replacingOccurrences(of: "ecdsa-sha2-", with: "ECDSA "),
                                     isEncrypted: isEncrypted)
        switch (keyType, curve) {
        case ("ecdsa-sha2-nistp256", "nistp256"):
            guard scalar.count <= 32 else { throw SSHPrivateKeyError.invalidFormat }
            let key: P256.Signing.PrivateKey
            do { key = try P256.Signing.PrivateKey(rawRepresentation: padded(scalar, to: 32)) }
            catch { throw SSHPrivateKeyError.invalidFormat }
            guard key.publicKey.x963Representation == publicPoint else {
                throw SSHPrivateKeyError.publicKeyMismatch
            }
            try validatePublicBlob(publicBlob, keyType: keyType,
                                   fields: [Data(curve.utf8), publicPoint])
            return Parsed(info: info, nioKey: NIOSSHPrivateKey(p256Key: key))
        case ("ecdsa-sha2-nistp384", "nistp384"):
            guard scalar.count <= 48 else { throw SSHPrivateKeyError.invalidFormat }
            let key: P384.Signing.PrivateKey
            do { key = try P384.Signing.PrivateKey(rawRepresentation: padded(scalar, to: 48)) }
            catch { throw SSHPrivateKeyError.invalidFormat }
            guard key.publicKey.x963Representation == publicPoint else {
                throw SSHPrivateKeyError.publicKeyMismatch
            }
            try validatePublicBlob(publicBlob, keyType: keyType,
                                   fields: [Data(curve.utf8), publicPoint])
            return Parsed(info: info, nioKey: NIOSSHPrivateKey(p384Key: key))
        case ("ecdsa-sha2-nistp521", "nistp521"):
            guard scalar.count <= 66 else { throw SSHPrivateKeyError.invalidFormat }
            let key: P521.Signing.PrivateKey
            do { key = try P521.Signing.PrivateKey(rawRepresentation: padded(scalar, to: 66)) }
            catch { throw SSHPrivateKeyError.invalidFormat }
            guard key.publicKey.x963Representation == publicPoint else {
                throw SSHPrivateKeyError.publicKeyMismatch
            }
            try validatePublicBlob(publicBlob, keyType: keyType,
                                   fields: [Data(curve.utf8), publicPoint])
            return Parsed(info: info, nioKey: NIOSSHPrivateKey(p521Key: key))
        default:
            throw SSHPrivateKeyError.invalidFormat
        }
    }

    private static func parseRSA(reader: inout SSHWireReader,
                                 publicBlob: Data,
                                 isEncrypted: Bool) throws -> Parsed {
        guard let modulus = reader.readData(),
              let exponent = reader.readData(),
              let privateExponent = reader.readData(),
              let iqmp = reader.readData(),
              let primeP = reader.readData(),
              let primeQ = reader.readData(),
              !modulus.isEmpty, !exponent.isEmpty, !privateExponent.isEmpty,
              !iqmp.isEmpty, !primeP.isEmpty, !primeQ.isEmpty else {
            throw SSHPrivateKeyError.invalidFormat
        }
        let n = BigUInt(normalizedScalar(modulus))
        let e = BigUInt(normalizedScalar(exponent))
        let d = BigUInt(normalizedScalar(privateExponent))
        let p = BigUInt(normalizedScalar(primeP))
        let q = BigUInt(normalizedScalar(primeQ))
        guard n > 0, e > 1, d > 0, p > 1, q > 1, p * q == n else {
            throw SSHPrivateKeyError.publicKeyMismatch
        }
        try validatePublicBlob(publicBlob, keyType: "ssh-rsa", fields: [exponent, modulus])
        let key = RSASHA2UserAuthPrivateKey(
            modulus: n,
            privateExponent: d,
            exponentBytes: Array(exponent),
            modulusBytes: Array(modulus)
        )
        return Parsed(
            info: SSHPrivateKeyInfo(kind: "RSA", isEncrypted: isEncrypted),
            nioKey: NIOSSHPrivateKey(custom: key)
        )
    }

    private static func validatePublicBlob(_ blob: Data, keyType: String, fields: [Data]) throws {
        var reader = SSHWireReader(data: blob)
        guard reader.readString() == keyType else { throw SSHPrivateKeyError.publicKeyMismatch }
        for field in fields {
            guard reader.readData() == field else { throw SSHPrivateKeyError.publicKeyMismatch }
        }
        guard reader.isAtEnd else { throw SSHPrivateKeyError.invalidFormat }
    }

    private static func normalizedScalar(_ data: Data) -> Data {
        var bytes = Array(data)
        while bytes.count > 1, bytes.first == 0 { bytes.removeFirst() }
        return Data(bytes)
    }

    private static func padded(_ data: Data, to length: Int) -> Data {
        guard data.count < length else { return data }
        return Data(repeating: 0, count: length - data.count) + data
    }

    // MARK: - OpenSSH 私钥解密（bcrypt KDF + AES-CTR/CBC）

    private static func decrypt(_ ciphertext: Data,
                                cipherName: String,
                                kdfName: String,
                                kdfOptions: Data,
                                passphrase: String) throws -> Data {
        let keyLength: Int
        let mode: CCMode
        switch cipherName {
        case "aes128-ctr": keyLength = 16; mode = CCMode(kCCModeCTR)
        case "aes192-ctr": keyLength = 24; mode = CCMode(kCCModeCTR)
        case "aes256-ctr": keyLength = 32; mode = CCMode(kCCModeCTR)
        case "aes128-cbc": keyLength = 16; mode = CCMode(kCCModeCBC)
        case "aes192-cbc": keyLength = 24; mode = CCMode(kCCModeCBC)
        case "aes256-cbc": keyLength = 32; mode = CCMode(kCCModeCBC)
        default: throw SSHPrivateKeyError.unsupportedCipher(cipherName)
        }
        guard kdfName == "bcrypt" else { throw SSHPrivateKeyError.unsupportedKDF(kdfName) }
        var options = SSHWireReader(data: kdfOptions)
        guard let salt = options.readData(), !salt.isEmpty,
              let rounds = options.readUInt32(), options.isAtEnd else {
            throw SSHPrivateKeyError.invalidFormat
        }
        guard rounds >= 1 else { throw SSHPrivateKeyError.invalidFormat }
        guard rounds <= 64 else { throw SSHPrivateKeyError.roundsTooHigh(Int(rounds)) }
        guard ciphertext.count % 16 == 0, !ciphertext.isEmpty else {
            throw SSHPrivateKeyError.invalidFormat
        }
        let derived = BcryptPBKDF.derive(
            password: Array(passphrase.utf8),
            salt: Array(salt),
            keyLength: keyLength + 16,
            rounds: Int(rounds)
        )
        return try aesDecrypt(
            ciphertext,
            key: Array(derived.prefix(keyLength)),
            iv: Array(derived.suffix(16)),
            mode: mode
        )
    }

    private static func aesDecrypt(_ ciphertext: Data,
                                   key: [UInt8],
                                   iv: [UInt8],
                                   mode: CCMode) throws -> Data {
        var cryptor: CCCryptorRef?
        let createStatus = CCCryptorCreateWithMode(
            CCOperation(kCCDecrypt),
            mode,
            CCAlgorithm(kCCAlgorithmAES),
            CCPadding(ccNoPadding),
            iv,
            key,
            key.count,
            nil, 0, 0,
            CCModeOptions(mode == CCMode(kCCModeCTR) ? kCCModeOptionCTR_BE : 0),
            &cryptor
        )
        guard createStatus == CCCryptorStatus(kCCSuccess), let cryptor else {
            throw SSHPrivateKeyError.invalidFormat
        }
        defer { CCCryptorRelease(cryptor) }
        var output = Data(count: ciphertext.count)
        var moved = 0
        let status = output.withUnsafeMutableBytes { outputBuffer in
            ciphertext.withUnsafeBytes { inputBuffer in
                CCCryptorUpdate(
                    cryptor,
                    inputBuffer.baseAddress,
                    ciphertext.count,
                    outputBuffer.baseAddress,
                    outputBuffer.count,
                    &moved
                )
            }
        }
        guard status == CCCryptorStatus(kCCSuccess), moved == ciphertext.count else {
            throw SSHPrivateKeyError.invalidFormat
        }
        return output
    }
}

/// SSH wire format 读取器：uint32 大端长度 + 内容。
private struct SSHWireReader {
    private let bytes: [UInt8]
    private var offset = 0

    init(data: Data) { bytes = Array(data) }

    var isAtEnd: Bool { offset == bytes.count }
    var remainingBytes: [UInt8] { offset < bytes.count ? Array(bytes[offset...]) : [] }

    mutating func readBytes(count: Int) -> [UInt8]? {
        guard count >= 0, offset + count <= bytes.count else { return nil }
        defer { offset += count }
        return Array(bytes[offset..<(offset + count)])
    }

    mutating func readUInt32() -> UInt32? {
        guard let raw = readBytes(count: 4) else { return nil }
        return raw.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    mutating func readData() -> Data? {
        guard let length = readUInt32(), length <= 1_048_576,
              let raw = readBytes(count: Int(length)) else { return nil }
        return Data(raw)
    }

    mutating func readString() -> String? {
        guard let data = readData() else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - RSA rsa-sha2-256 用户认证

/// RSA 私钥登录：公钥/签名复用 RSASHA2.swift 的 rsa-sha2-256 类型（已在
/// SSHService 的算法表里注册），签名是 SHA-256，不是 Citadel 自带的 ssh-rsa(SHA-1)。
/// 注意：NIOSSH fork 没有 RFC 8332 的「算法名与公钥 blob 标签分离」钩子，
/// 这里算法名与 blob 标签同为 rsa-sha2-256。OpenSSH 能解析这种标签的 RSA 公钥
/// （ssh-keygen 实测同指纹），但未经真机服务器验证；个别服务器若拒绝，
/// 会走密码回退（存了密码时）或报私钥被拒绝。
final class RSASHA2UserAuthPrivateKey: NIOSSHPrivateKeyProtocol {
    static let keyPrefix = "rsa-sha2-256"

    private let modulus: BigUInt
    private let privateExponent: BigUInt
    private let _publicKey: RSASHA256PublicKey

    var publicKey: NIOSSHPublicKeyProtocol { _publicKey }

    init(modulus: BigUInt, privateExponent: BigUInt,
         exponentBytes: [UInt8], modulusBytes: [UInt8]) {
        self.modulus = modulus
        self.privateExponent = privateExponent
        self._publicKey = RSASHA256PublicKey(
            exponentBytes: exponentBytes,
            modulusBytes: modulusBytes
        )
    }

    func signature<D: DataProtocol>(for data: D) throws -> NIOSSHSignatureProtocol {
        let modulusByteCount = (modulus.bitWidth + 7) / 8
        let tail = RSASHA2UserAuthPrivateKey.digestInfoPrefix
            + Array(SHA256.hash(data: Data(data)))
        guard modulusByteCount >= tail.count + 11 else {
            throw SSHPrivateKeyError.invalidFormat
        }
        var encoded: [UInt8] = [0x00, 0x01]
        encoded += [UInt8](repeating: 0xFF, count: modulusByteCount - tail.count - 3)
        encoded.append(0x00)
        encoded += tail
        let signed = BigUInt(Data(encoded)).power(privateExponent, modulus: modulus)
        var signature = Array(signed.serialize())
        guard signature.count <= modulusByteCount else {
            throw SSHPrivateKeyError.invalidFormat
        }
        signature = [UInt8](repeating: 0, count: modulusByteCount - signature.count) + signature
        return RSASHA256Signature(rawRepresentation: Data(signature))
    }

    static let digestInfoPrefix: [UInt8] = [
        0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01,
        0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20,
    ]
}

// MARK: - bcrypt_pbkdf（OpenSSH 私钥口令派生）

/// OpenBSD bcrypt_pbkdf 的 Swift 实现：SHA512 预处理 + EksBlowfish。
/// Blowfish P/S 常量是 pi 的十六进制小数位，Base64 内嵌（1042 个大端 UInt32）。
enum BcryptPBKDF {
    static func derive(password: [UInt8], salt: [UInt8], keyLength: Int, rounds: Int) -> [UInt8] {
        let sha2pass = Array(SHA512.hash(data: Data(password)))
        let stride = (keyLength + 31) / 32
        var amount = (keyLength + stride - 1) / stride
        var key = [UInt8](repeating: 0, count: keyLength)
        var remaining = keyLength
        var count: UInt32 = 1
        while remaining > 0 {
            var saltInput = salt
            saltInput += [UInt8(count >> 24), UInt8((count >> 16) & 0xFF),
                          UInt8((count >> 8) & 0xFF), UInt8(count & 0xFF)]
            var sha2salt = Array(SHA512.hash(data: Data(saltInput)))
            var tmp = bcryptHash(sha2pass: sha2pass, sha2salt: sha2salt)
            var out = tmp
            if rounds > 1 {
                for _ in 1..<rounds {
                    sha2salt = Array(SHA512.hash(data: Data(tmp)))
                    tmp = bcryptHash(sha2pass: sha2pass, sha2salt: sha2salt)
                    for index in out.indices { out[index] ^= tmp[index] }
                }
            }
            amount = min(amount, remaining)
            var written = 0
            while written < amount {
                let destination = written * stride + Int(count - 1)
                if destination >= keyLength { break }
                key[destination] = out[written]
                written += 1
            }
            remaining -= written
            count += 1
        }
        return key
    }

    private static func bcryptHash(sha2pass: [UInt8], sha2salt: [UInt8]) -> [UInt8] {
        var state = BlowfishState()
        state.expand(salt: sha2salt, key: sha2pass)
        for _ in 0..<64 {
            state.expand0(key: sha2salt)
            state.expand0(key: sha2pass)
        }
        let ciphertext = Array("OxychromaticBlowfishSwatDynamite".utf8)
        var words: [UInt32] = []
        var offset = 0
        for _ in 0..<8 {
            words.append(stream2word(ciphertext, offset: &offset))
        }
        for _ in 0..<64 {
            for index in stride(from: 0, to: 8, by: 2) {
                let encrypted = state.encrypt(words[index], words[index + 1])
                words[index] = encrypted.0
                words[index + 1] = encrypted.1
            }
        }
        return words.flatMap { word in
            [UInt8(word & 0xFF), UInt8((word >> 8) & 0xFF),
             UInt8((word >> 16) & 0xFF), UInt8(word >> 24)]
        }
    }

    fileprivate static func stream2word(_ data: [UInt8], offset: inout Int) -> UInt32 {
        var word: UInt32 = 0
        for _ in 0..<4 {
            word = (word << 8) | UInt32(data[offset])
            offset = (offset + 1) % data.count
        }
        return word
    }
}

private struct BlowfishState {
    private var p: [UInt32]
    private var s: [UInt32]

    init() {
        let words = Self.initialWords
        p = Array(words.prefix(18))
        s = Array(words.dropFirst(18))
    }

    private static let initialWords: [UInt32] = {
        guard let data = Data(base64Encoded: constantsBase64), data.count == 1042 * 4 else {
            return [UInt32](repeating: 0, count: 1042)
        }
        var words: [UInt32] = []
        words.reserveCapacity(1042)
        var index = 0
        while index < data.count {
            let b0: UInt32 = UInt32(data[index]) << 24
            let b1: UInt32 = UInt32(data[index + 1]) << 16
            let b2: UInt32 = UInt32(data[index + 2]) << 8
            let b3: UInt32 = UInt32(data[index + 3])
            words.append(b0 | b1 | b2 | b3)
            index += 4
        }
        return words
    }()

    private func f(_ x: UInt32) -> UInt32 {
        ((s[Int(x >> 24)] &+ s[256 + Int((x >> 16) & 0xFF)])
            ^ s[512 + Int((x >> 8) & 0xFF)]) &+ s[768 + Int(x & 0xFF)]
    }

    func encrypt(_ leftInput: UInt32, _ rightInput: UInt32) -> (UInt32, UInt32) {
        var left = leftInput
        var right = rightInput
        for index in 0..<16 {
            left ^= p[index]
            right ^= f(left)
            swap(&left, &right)
        }
        swap(&left, &right)
        right ^= p[16]
        left ^= p[17]
        return (left, right)
    }

    mutating func expand0(key: [UInt8]) {
        var offset = 0
        for index in p.indices {
            p[index] ^= BcryptPBKDF.stream2word(key, offset: &offset)
        }
        var left: UInt32 = 0
        var right: UInt32 = 0
        for index in stride(from: 0, to: 18, by: 2) {
            (left, right) = encrypt(left, right)
            p[index] = left
            p[index + 1] = right
        }
        for index in stride(from: 0, to: 1024, by: 2) {
            (left, right) = encrypt(left, right)
            s[index] = left
            s[index + 1] = right
        }
    }

    mutating func expand(salt: [UInt8], key: [UInt8]) {
        var keyOffset = 0
        for index in p.indices {
            p[index] ^= BcryptPBKDF.stream2word(key, offset: &keyOffset)
        }
        var left: UInt32 = 0
        var right: UInt32 = 0
        var saltOffset = 0
        for index in stride(from: 0, to: 18, by: 2) {
            left ^= BcryptPBKDF.stream2word(salt, offset: &saltOffset)
            right ^= BcryptPBKDF.stream2word(salt, offset: &saltOffset)
            (left, right) = encrypt(left, right)
            p[index] = left
            p[index + 1] = right
        }
        for index in stride(from: 0, to: 1024, by: 2) {
            left ^= BcryptPBKDF.stream2word(salt, offset: &saltOffset)
            right ^= BcryptPBKDF.stream2word(salt, offset: &saltOffset)
            (left, right) = encrypt(left, right)
            s[index] = left
            s[index + 1] = right
        }
    }

    private static let constantsBase64 = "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"
}
