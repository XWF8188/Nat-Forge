import Foundation
import CryptoKit
import Citadel
import NIOCore
import NIOSSH

/// host key 的本地记录（TOFU：首次连接记下，之后不一致就拒绝）。
enum HostKeyStore {
    private static func key(host: String, port: Int) -> String {
        "hostkey.\(host.lowercased()):\(port)"
    }

    static func storedKey(host: String, port: Int) -> String? {
        UserDefaults.standard.string(forKey: key(host: host, port: port))
    }

    static func store(_ publicKey: String, host: String, port: Int) {
        UserDefaults.standard.set(publicKey, forKey: key(host: host, port: port))
    }

    static func forget(host: String, port: Int) {
        UserDefaults.standard.removeObject(forKey: key(host: host, port: port))
    }

    /// OpenSSH 风格指纹：SHA256:<base64>（去掉末尾 =）。
    static func fingerprint(ofOpenSSHPublicKey publicKey: String) -> String {
        let parts = publicKey.split(separator: " ")
        guard parts.count >= 2, let data = Data(base64Encoded: String(parts[1])) else {
            return publicKey
        }
        let digest = SHA256.hash(data: data)
        let base64 = Data(digest).base64EncodedString().trimmingCharacters(in: CharacterSet(charactersIn: "="))
        return "SHA256:\(base64)"
    }
}

struct HostKeyMismatchError: Error {}

/// Citadel 的 .custom 委托入口：把服务器出示的 host key 和本地记录比对。
final class TOFUHostKeyDelegate: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    enum Outcome {
        case firstSeen(fingerprint: String)
        case matched(fingerprint: String)
        case mismatched(storedFingerprint: String, presentedFingerprint: String)
    }

    private let host: String
    private let port: Int
    private let lock = NSLock()
    private var _outcome: Outcome?

    var outcome: Outcome? {
        lock.lock()
        defer { lock.unlock() }
        return _outcome
    }

    init(host: String, port: Int) {
        self.host = host
        self.port = port
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let presented = String(openSSHPublicKey: hostKey)
        let fingerprint = HostKeyStore.fingerprint(ofOpenSSHPublicKey: presented)

        if let stored = HostKeyStore.storedKey(host: host, port: port) {
            if stored == presented {
                setOutcome(.matched(fingerprint: fingerprint))
                validationCompletePromise.succeed(())
            } else {
                setOutcome(.mismatched(
                    storedFingerprint: HostKeyStore.fingerprint(ofOpenSSHPublicKey: stored),
                    presentedFingerprint: fingerprint
                ))
                validationCompletePromise.fail(HostKeyMismatchError())
            }
        } else {
            HostKeyStore.store(presented, host: host, port: port)
            setOutcome(.firstSeen(fingerprint: fingerprint))
            validationCompletePromise.succeed(())
        }
    }

    private func setOutcome(_ outcome: Outcome) {
        lock.lock()
        _outcome = outcome
        lock.unlock()
    }
}

/// 双凭据回退委托：按服务器设定的优先顺序逐个尝试私钥/密码。
/// 第一种被服务器拒绝（或服务器根本不提供这种登录方式）时自动试下一种；
/// 两种都失败才让连接报错。记录尝试/跳过情况，供界面提示与错误文案使用。
final class SSHFallbackAuthDelegate: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let username: String
    private let password: String?
    private let parsedKey: SSHPrivateKeyParser.Parsed?
    private let lock = NSLock()
    private var queue: [SSHAuthKind]
    private var _attempted: [SSHAuthKind] = []
    private var _skipped: [SSHAuthKind] = []

    init(username: String, credentials: SSHCredentials, parsedKey: SSHPrivateKeyParser.Parsed?) {
        self.username = username
        self.password = credentials.password
        self.parsedKey = parsedKey
        // 私钥解析失败且已降级为只用密码时，队列里不再放私钥
        self.queue = credentials.orderedKinds.filter { kind in
            kind == .password || parsedKey != nil
        }
    }

    var attemptedKinds: [SSHAuthKind] {
        lock.lock(); defer { lock.unlock() }
        return _attempted
    }

    var skippedKinds: [SSHAuthKind] {
        lock.lock(); defer { lock.unlock() }
        return _skipped
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        lock.lock()
        var offer: NIOSSHUserAuthenticationOffer?
        while !queue.isEmpty {
            let kind = queue.removeFirst()
            switch kind {
            case .privateKey:
                guard availableMethods.contains(.publicKey), let parsedKey else {
                    _skipped.append(kind)
                    continue
                }
                _attempted.append(kind)
                offer = NIOSSHUserAuthenticationOffer(
                    username: username, serviceName: "",
                    offer: .privateKey(.init(privateKey: parsedKey.nioKey)))
            case .password:
                guard availableMethods.contains(.password), let password, !password.isEmpty else {
                    _skipped.append(kind)
                    continue
                }
                _attempted.append(kind)
                offer = NIOSSHUserAuthenticationOffer(
                    username: username, serviceName: "",
                    offer: .password(.init(password: password)))
            }
            break
        }
        lock.unlock()
        // nil = 没有更多方式可试，连接以认证失败结束
        nextChallengePromise.succeed(offer)
    }
}

/// SSH 失败分类：状态探测据此判定离线，认证失败不误报离线。
enum SSHFailureKind: Equatable {
    case offlineImmediate   // 连接拒绝/DNS：明确连不上，立即离线
    case offlineSuspect     // 超时等：连续 2 次才离线，防单次抖动误报
    case authentication     // 认证失败：服务器在线，只报认证错误
    case other
}

/// SSH 执行过程抛给界面的事件。
enum SSHRunEvent {
    case log(String)          // 一段原始输出（可能不以换行结尾）
    case notice(String)       // App 自己的提示，如 host key 指纹
    case finished             // 命令正常结束（退出码 0）
    case failed(String, SSHFailureKind = .other, exitCode: Int? = nil)  // 大白话错误+分类+命令退出码
}

/// 流式增量 UTF-8 解码：SSH 分块可能把一个多字节字符劈在两块之间，
/// 逐块 String(decoding:) 会把劈开的字符变成两个 �。
/// 这里把尾部不完整序列留到下一块拼齐再解；真正非法的字节才出 �。
struct IncrementalUTF8Decoder {
    private var pending: [UInt8] = []

    mutating func decode(_ bytes: some Collection<UInt8>) -> String {
        pending.append(contentsOf: bytes)
        var output: [UInt8] = []
        var index = 0
        while index < pending.count {
            let lead = pending[index]
            let length: Int
            switch lead {
            case 0x00...0x7F: length = 1
            case 0xC2...0xDF: length = 2
            case 0xE0...0xEF: length = 3
            case 0xF0...0xF4: length = 4
            default: length = 0   // 续字节/过长编码首字节，非法
            }
            if length == 0 {
                output.append(contentsOf: [0xEF, 0xBF, 0xBD])
                index += 1
                continue
            }
            let available = pending.count - index
            if available < length {
                // 尾部不完整：已到的续字节都合法就留待下一块，否则是非法字节
                let continuationsValid = pending[(index + 1)...]
                    .allSatisfy { (0x80...0xBF).contains($0) }
                if continuationsValid { break }
                output.append(contentsOf: [0xEF, 0xBF, 0xBD])
                index += 1
                continue
            }
            let sequence = Array(pending[index..<(index + length)])
            if String(bytes: sequence, encoding: .utf8) != nil {
                output.append(contentsOf: sequence)
                index += length
            } else {
                output.append(contentsOf: [0xEF, 0xBF, 0xBD])
                index += 1
            }
        }
        pending = Array(pending[index...])
        return String(decoding: output, as: UTF8.self)
    }

    /// 流结束时调用：还剩的不完整尾巴按一个 � 收尾。
    mutating func flush() -> String {
        guard !pending.isEmpty else { return "" }
        pending = []
        return "\u{FFFD}"
    }
}

enum SSHService {
    /// 从 Keychain 读一台服务器的登录凭据（密码+私钥+口令+优先顺序）。
    /// 两种都没存时抛中文错误；私钥内容不在这里解析（连接时解析，失败可回退密码）。
    static func credentials(for server: ServerProfile) throws -> SSHCredentials {
        let credentials = SSHCredentials(
            password: KeychainStore.password(for: server.id),
            privateKey: KeychainStore.privateKey(for: server.id),
            privateKeyPassphrase: KeychainStore.privateKeyPassphrase(for: server.id),
            priority: server.authPriority
        )
        guard !credentials.orderedKinds.isEmpty else {
            throw SSHCredentialError(message: L10n.c("svc.noCredentials"))
        }
        return credentials
    }

    /// 连接服务器并流式执行命令（凭据自动从 Keychain 读）。
    /// secretToken（Cloudflare Tunnel token）走秘密通道：经 SFTP 写进服务器
    /// /tmp 下随机名的 0600 临时文件，命令开头读进 TUNNEL_TOKEN 环境变量后
    /// 立刻删文件。token 不进命令字符串、不进日志、不存预设。
    static func run(server: ServerProfile, command: String,
                    secretToken: String? = nil,
                    logOperation: String = "ssh.execute",
                    logOnSuccess: Bool = true,
                    connectTimeoutSeconds: Int = 20) -> AsyncStream<SSHRunEvent> {
        do {
            return run(server: server, credentials: try credentials(for: server),
                       command: command, secretToken: secretToken,
                       logOperation: logOperation,
                       logOnSuccess: logOnSuccess,
                       connectTimeoutSeconds: connectTimeoutSeconds)
        } catch {
            AppLog.failure(.ssh, operation: logOperation,
                           serverName: server.name, error: error)
            let message = (error as? LocalizedError)?.errorDescription ?? L10n.c("svc.credentialsReadFailed")
            return AsyncStream { continuation in
                continuation.yield(.failed(message, .authentication))
                continuation.finish()
            }
        }
    }

    /// 连接服务器并流式执行命令。取消订阅（界面点断开）会断开 SSH。
    /// 命令统一用 bash -c 包一层，保证 <(curl ...) 进程替换在任何登录 shell 下都能跑。
    /// 登录按凭据优先顺序尝试，第一种被拒绝自动回退第二种。
    static func run(server: ServerProfile, credentials: SSHCredentials, command: String,
                    secretToken: String? = nil,
                    logOperation: String = "ssh.execute",
                    logOnSuccess: Bool = true,
                    connectTimeoutSeconds: Int = 20) -> AsyncStream<SSHRunEvent> {
        AsyncStream { continuation in
            // 后台执行：私钥解析/连接不占主线程，掉线台不卡界面滑动
            let task = Task.detached(priority: .utility) {
                let logStart = Date()
                // 先解析私钥：解析失败且存了密码时降级为只用密码并明说；
                // 没存密码则直接报私钥解析错误，不连服务器。
                var parsedKey: SSHPrivateKeyParser.Parsed?
                var keyProblem: String?
                if let privateKey = credentials.privateKey,
                   !privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    do {
                        parsedKey = try SSHPrivateKeyParser.parse(
                            privateKey: privateKey,
                            passphrase: credentials.privateKeyPassphrase)
                    } catch {
                        keyProblem = (error as? LocalizedError)?.errorDescription
                            ?? L10n.c("svc.keyParseFailed")
                    }
                }
                let hasPassword = !(credentials.password ?? "").isEmpty
                if parsedKey == nil, keyProblem != nil, !hasPassword {
                    AppLog.record(.ssh, .error, operation: logOperation,
                                  serverName: server.name, success: false,
                                  errorCode: "privateKeyParseFailed",
                                  durationMs: AppLogStore.durationMs(since: logStart))
                    continuation.yield(.failed(keyProblem ?? L10n.c("svc.keyParseFailed"), .authentication))
                    continuation.finish()
                    return
                }

                let delegate = TOFUHostKeyDelegate(host: server.host, port: server.port)
                let authDelegate = SSHFallbackAuthDelegate(
                    username: server.username, credentials: credentials, parsedKey: parsedKey)
                var settings = SSHClientSettings(
                    host: server.host,
                    port: server.port,
                    authenticationMethod: { .custom(authDelegate) },
                    hostKeyValidator: .custom(delegate)
                )
                settings.connectTimeout = .seconds(Int64(max(connectTimeoutSeconds, 1)))
                // 启用全部算法（含 AES-CTR、DH group14、RSA 主机密钥等兼容项）：
                // 有些服务器 SSH 配置只提供这些，默认集会 keyExchangeNegotiationFailure。
                // 协商优先选现代算法，兼容项只在服务器别无选择时才用上。
                var algorithms = SSHAlgorithms.all
                // .all 只带老的 ssh-rsa（SHA-1）；再补 rsa-sha2-256/512，
                // 只有 RSA 主机密钥的服务器也能直连，不用手动补 ed25519。
                // rsa-sha2-256 同时是 RSA 私钥登录的签名算法。
                algorithms.publicKeyAlgorihtms = .add([
                    (Insecure.RSA.PublicKey.self, Insecure.RSA.Signature.self),
                    (RSASHA256PublicKey.self, RSASHA256Signature.self),
                    (RSASHA512PublicKey.self, RSASHA512Signature.self),
                ])
                settings.algorithms = algorithms

                var client: SSHClient?
                do {
                    if let keyProblem {
                        continuation.yield(.notice(L10n.cf("svc.keyUnusableUsePassword", keyProblem)))
                    } else if credentials.orderedKinds.count > 1 {
                        let first = credentials.orderedKinds[0].displayName
                        let second = credentials.orderedKinds[1].displayName
                        continuation.yield(.notice(L10n.cf("svc.loginOrder", first, second)))
                    }
                    continuation.yield(.notice(L10n.cf("svc.connecting", server.host, server.port)))
                    let connected = try await SSHClient.connect(to: settings)
                    client = connected

                    switch delegate.outcome {
                    case .firstSeen(let fingerprint):
                        continuation.yield(.notice(L10n.cf("svc.firstSeenFingerprintLong", fingerprint)))
                    case .matched(let fingerprint):
                        continuation.yield(.notice(L10n.cf("svc.fingerprintOK", fingerprint)))
                    case .mismatched, .none:
                        break
                    }
                    let attempted = authDelegate.attemptedKinds
                    if attempted.count > 1, let used = attempted.last {
                        let failed = attempted.dropLast().map(\.displayName).joined(separator: L10n.c("svc.listSeparator"))
                        continuation.yield(.notice(L10n.cf("svc.authFallback", failed, used.displayName)))
                    } else if let used = attempted.last, credentials.orderedKinds.count > 1 {
                        continuation.yield(.notice(L10n.cf("svc.loggedInWith", used.displayName)))
                    }

                    var effectiveCommand = command
                    if let secretToken, !secretToken.isEmpty {
                        let tokenFile = "/tmp/.natssh-token-\(ForgeCommandBuilder.randomHex(bytes: 8))"
                        // 先以 0600 建空文件，再 SFTP 写入，避免默认权限窗口
                        _ = try await connected.executeCommand(
                            "umask 077; : > \(ForgeCommandBuilder.shellQuoted(tokenFile))")
                        let sftp = try await connected.openSFTP()
                        do {
                            try await sftp.withFile(filePath: tokenFile, flags: [.write]) { file in
                                try await file.write(ByteBuffer(string: secretToken))
                            }
                            try await sftp.close()
                        } catch {
                            try? await sftp.close()
                            _ = try? await connected.executeCommand(
                                "rm -f \(ForgeCommandBuilder.shellQuoted(tokenFile))")
                            throw error
                        }
                        effectiveCommand =
                            "TUNNEL_TOKEN=$(cat \(ForgeCommandBuilder.shellQuoted(tokenFile))); " +
                            "rm -f \(ForgeCommandBuilder.shellQuoted(tokenFile)); " +
                            "export TUNNEL_TOKEN; " + command
                        continuation.yield(.notice("Tunnel token 已通过加密通道送达（不进命令与日志）。"))
                    }
                    continuation.yield(.notice(L10n.c("svc.connectedExecuting")))
                    let wrapped = "bash -c \(ForgeCommandBuilder.shellQuoted(effectiveCommand))"
                    let stream = try await connected.executeCommandStream(wrapped)
                    var decoder = IncrementalUTF8Decoder()
                    for try await event in stream {
                        try Task.checkCancellation()
                        switch event {
                        case .stdout(let buffer), .stderr(let buffer):
                            let text = decoder.decode(buffer.readableBytesView)
                            if !text.isEmpty {
                                continuation.yield(.log(text))
                            }
                        }
                    }
                    let tail = decoder.flush()
                    if !tail.isEmpty {
                        continuation.yield(.log(tail))
                    }
                    if logOnSuccess {
                        AppLog.success(.ssh, operation: logOperation,
                                       serverName: server.name, since: logStart)
                    }
                    continuation.yield(.finished)
                } catch is CancellationError {
                    AppLog.record(.ssh, .warning, operation: logOperation,
                                  serverName: server.name, success: false,
                                  errorCode: "cancelled",
                                  durationMs: AppLogStore.durationMs(since: logStart))
                    continuation.yield(.failed(L10n.c("svc.disconnectedScriptMayRun")))
                } catch {
                    AppLog.failure(.ssh, operation: logOperation,
                                   serverName: server.name, error: error,
                                   since: logStart)
                    let failure = failureInfo(
                        for: error, delegate: delegate, server: server,
                        authDelegate: authDelegate, keyProblem: keyProblem,
                        connectTimeoutSeconds: connectTimeoutSeconds)
                    continuation.yield(.failed(failure.message, failure.kind, exitCode: failure.exitCode))
                }

                if let client {
                    try? await client.close()
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    struct StatusError: Error {
        let message: String
        var kind: SSHFailureKind = .other
    }

    /// 真 PTY 交互终端连接（v1.1.1）：请求 PTY + shell 长连接，
    /// 输入字节直达服务器 PTY（Ctrl+C 是真 SIGINT，vim/top 可用），
    /// 窗口尺寸变化发 WindowChangeRequest。断开 = 取消任务关通道。
    final class TerminalConnection: @unchecked Sendable {
        private let lock = NSLock()
        private var writer: TTYStdinWriter?
        private var task: Task<Void, Never>?

        fileprivate func attach(writer: TTYStdinWriter) {
            lock.lock(); self.writer = writer; lock.unlock()
        }

        fileprivate func attach(task: Task<Void, Never>) {
            lock.lock(); self.task = task; lock.unlock()
        }

        func send(_ data: Data) {
            lock.lock(); let writer = self.writer; lock.unlock()
            guard let writer, !data.isEmpty else { return }
            Task { try? await writer.write(ByteBuffer(bytes: data)) }
        }

        func resize(cols: Int, rows: Int) {
            lock.lock(); let writer = self.writer; lock.unlock()
            guard let writer else { return }
            Task {
                try? await writer.changeSize(
                    cols: cols, rows: rows, pixelWidth: 0, pixelHeight: 0)
            }
        }

        func close() {
            lock.lock(); let task = self.task; lock.unlock()
            task?.cancel()
        }
    }

    static func openTerminal(
        server: ServerProfile, cols: Int, rows: Int,
        onData: @escaping @Sendable (Data) -> Void,
        onNotice: @escaping @Sendable (String) -> Void,
        onEnd: @escaping @Sendable (String?) -> Void
    ) -> TerminalConnection {
        let connection = TerminalConnection()
        let task = Task {
            let logStart = Date()
            var logConnected = false
            var client: SSHClient?
            var delegate: TOFUHostKeyDelegate?
            var authDelegate: SSHFallbackAuthDelegate?
            var keyProblem: String?
            do {
                let credentials = try credentials(for: server)
                var parsedKey: SSHPrivateKeyParser.Parsed?
                if let privateKey = credentials.privateKey,
                   !privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    do {
                        parsedKey = try SSHPrivateKeyParser.parse(
                            privateKey: privateKey,
                            passphrase: credentials.privateKeyPassphrase)
                    } catch {
                        keyProblem = (error as? LocalizedError)?.errorDescription
                            ?? L10n.c("svc.keyParseFailed")
                    }
                }
                let hasPassword = !(credentials.password ?? "").isEmpty
                if parsedKey == nil, keyProblem != nil, !hasPassword {
                    AppLog.record(.ssh, .error, operation: "ssh.terminal",
                                  serverName: server.name, success: false,
                                  errorCode: "privateKeyParseFailed",
                                  durationMs: AppLogStore.durationMs(since: logStart))
                    onEnd(keyProblem ?? L10n.c("svc.keyParseFailed"))
                    return
                }
                let hostDelegate = TOFUHostKeyDelegate(host: server.host, port: server.port)
                delegate = hostDelegate
                let fallback = SSHFallbackAuthDelegate(
                    username: server.username, credentials: credentials, parsedKey: parsedKey)
                authDelegate = fallback
                var settings = SSHClientSettings(
                    host: server.host,
                    port: server.port,
                    authenticationMethod: { .custom(fallback) },
                    hostKeyValidator: .custom(hostDelegate)
                )
                settings.connectTimeout = .seconds(20)
                var algorithms = SSHAlgorithms.all
                algorithms.publicKeyAlgorihtms = .add([
                    (Insecure.RSA.PublicKey.self, Insecure.RSA.Signature.self),
                    (RSASHA256PublicKey.self, RSASHA256Signature.self),
                    (RSASHA512PublicKey.self, RSASHA512Signature.self),
                ])
                settings.algorithms = algorithms
                if let keyProblem {
                    onNotice(L10n.cf("svc.keyUnusableUsePasswordShort", keyProblem))
                }
                onNotice(L10n.cf("svc.connecting", server.host, server.port))
                let connected = try await SSHClient.connect(to: settings)
                client = connected
                if case .firstSeen(let fingerprint) = hostDelegate.outcome {
                    onNotice(L10n.cf("svc.firstSeenFingerprintShort", fingerprint))
                }
                let request = SSHChannelRequestEvent.PseudoTerminalRequest(
                    wantReply: true,
                    term: "xterm-256color",
                    terminalCharacterWidth: cols,
                    terminalRowHeight: rows,
                    terminalPixelWidth: 0,
                    terminalPixelHeight: 0,
                    terminalModes: .init([.ECHO: 1])
                )
                try await connected.withPTY(request) { inbound, outbound in
                    logConnected = true
                    AppLog.success(.ssh, operation: "ssh.terminal",
                                   serverName: server.name, since: logStart)
                    connection.attach(writer: outbound)
                    onNotice(L10n.c("svc.connected"))
                    for try await output in inbound {
                        try Task.checkCancellation()
                        switch output {
                        case .stdout(let buffer), .stderr(let buffer):
                            onData(Data(buffer.readableBytesView))
                        }
                    }
                }
                onEnd(nil)
            } catch is CancellationError {
                // 已连接后用户主动断开是正常操作，不记失败；连接中取消记警告
                if !logConnected {
                    AppLog.record(.ssh, .warning, operation: "ssh.terminal",
                                  serverName: server.name, success: false,
                                  errorCode: "cancelled",
                                  durationMs: AppLogStore.durationMs(since: logStart))
                }
                onEnd(L10n.c("svc.disconnected"))
            } catch {
                AppLog.failure(.ssh, operation: "ssh.terminal",
                               serverName: server.name, error: error,
                               since: logStart)
                if let delegate {
                    onEnd(friendlyMessage(
                        for: error, delegate: delegate, server: server,
                        authDelegate: authDelegate, keyProblem: keyProblem))
                } else {
                    onEnd((error as? LocalizedError)?.errorDescription
                        ?? L10n.cf("svc.connectFailed", String(reflecting: error)))
                }
            }
            if let client {
                try? await client.close()
            }
        }
        connection.attach(task: task)
        return connection
    }

    /// 拉一台服务器的实时状态（CPU/内存/硬盘/网速/负载/运行时间）。
    /// 登录走与部署/AI 工具相同的双凭据回退认证。
    /// 状态探测并发闸门：全 App 最多 2 台同时探测，其余排队错峰，
    /// 掉线台占满超时也不拖慢其它台与页面滑动。
    private actor StatusProbeGate {
        static let shared = StatusProbeGate()
        private var running = 0
        private var waiters: [CheckedContinuation<Void, Never>] = []
        func acquire() async {
            if running < 2 { running += 1; return }
            await withCheckedContinuation { waiters.append($0) }
        }
        func release() {
            if waiters.isEmpty { running = max(running - 1, 0) }
            else { waiters.removeFirst().resume() }
        }
    }

    static func fetchStatus(server: ServerProfile) async throws -> ServerStatus {
        await StatusProbeGate.shared.acquire()
        if Task.isCancelled {
            await StatusProbeGate.shared.release()
            throw CancellationError()
        }
        defer { Task { await StatusProbeGate.shared.release() } }
        // 连接 5 秒、整体 8 秒封顶：掉线台快速失败，不再等 20 秒
        return try await withThrowingTaskGroup(of: ServerStatus.self) { group in
            group.addTask(priority: .utility) {
                var output = ""
                for await event in run(server: server, command: ServerStatus.probeCommand,
                                       logOperation: "ssh.status", logOnSuccess: false,
                                       connectTimeoutSeconds: 5) {
                    switch event {
                    case .log(let text): output += text
                    case .failed(let message, let kind, _):
                        throw StatusError(message: message, kind: kind)
                    case .notice, .finished: break
                    }
                }
                let status = ServerStatus.parse(output)
                if status.memTotalKB == 0, status.osName.isEmpty {
                    throw StatusError(message: L10n.c("svc.statusUnreadable"))
                }
                return status
            }
            group.addTask {
                try await Task.sleep(for: .seconds(8))
                throw StatusError(message: L10n.c("svc.timeoutShort"), kind: .offlineSuspect)
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else {
                throw StatusError(message: L10n.c("svc.timeoutShort"), kind: .offlineSuspect)
            }
            return result
        }
    }

    /// 把英文错误翻成大白话，并给出下一步怎么办。
    static func friendlyMessage(for error: Error, delegate: TOFUHostKeyDelegate, server: ServerProfile,
                                authDelegate: SSHFallbackAuthDelegate? = nil,
                                keyProblem: String? = nil) -> String {
        failureInfo(for: error, delegate: delegate, server: server,
                    authDelegate: authDelegate, keyProblem: keyProblem).message
    }

    static func failureInfo(for error: Error, delegate: TOFUHostKeyDelegate, server: ServerProfile,
                            authDelegate: SSHFallbackAuthDelegate? = nil,
                            keyProblem: String? = nil,
                            connectTimeoutSeconds: Int = 20) -> (message: String, kind: SSHFailureKind, exitCode: Int?) {
        if case .mismatched(let stored, let presented) = delegate.outcome {
            return (L10n.cf("svc.fingerprintChanged", stored, presented), .other, nil)
        }
        if error is HostKeyMismatchError {
            return (L10n.c("svc.fingerprintMismatch"), .other, nil)
        }
        if let failed = error as? SSHClient.CommandFailed {
            return (L10n.cf("svc.commandExitCode", failed.exitCode), .other, Int(failed.exitCode))
        }

        let text = String(describing: error).lowercased()
        // 先判明确的网络/通道/协商类错误，最后才判认证：
        // 以前「试过登录 + 错误里带 failed」就报认证失败，
        // 通道打开失败、命令执行失败等登录后错误全被误报成密码不对。
        if text.contains("connecttimeout") || text.contains("timed out") || text.contains("timeout") {
            return (L10n.c(connectTimeoutSeconds <= 5 ? "svc.timeoutShort" : "svc.timeout"), .offlineSuspect, nil)
        }
        if text.contains("connection refused") || text.contains("econnrefused") {
            return (L10n.c("svc.refused"), .offlineImmediate, nil)
        }
        if text.contains("unknown host") || text.contains("nodename") || text.contains("dns") || text.contains("name resolution") {
            return (L10n.c("svc.dnsFailed"), .offlineImmediate, nil)
        }
        if text.contains("invalidhostkey") {
            return (L10n.c("svc.fingerprintVerifyFailed"), .other, nil)
        }
        if text.contains("channel") {
            return (L10n.c("svc.channelFailed"), .offlineSuspect, nil)
        }
        // 认证失败只认明确标记，不认光秃秃的 failed/authentication 子串
        if text.contains("allauthentication")
            || text.contains("authenticationfailed")
            || text.contains("authentication failed")
            || text.contains("invalid credentials")
            || text.contains("permission denied") {
            return (authFailureMessage(authDelegate: authDelegate, keyProblem: keyProblem), .authentication, nil)
        }
        return (L10n.cf("svc.connectOrExecFailed", String(reflecting: error)), .offlineSuspect, nil)
    }

    /// 登录失败文案：说清试了哪几种、哪种被服务器关着、下一步查什么。
    static func authFailureMessage(authDelegate: SSHFallbackAuthDelegate?,
                                   keyProblem: String?) -> String {
        let attempted = authDelegate?.attemptedKinds ?? []
        let skipped = authDelegate?.skippedKinds ?? []
        var parts: [String] = []
        if attempted.count > 1 {
            parts.append(L10n.c("svc.authBothRejected"))
        } else if attempted == [.privateKey] {
            parts.append(L10n.c("svc.authKeyRejected"))
        } else if attempted == [.password] {
            parts.append(L10n.c("svc.authPasswordRejected"))
        } else {
            parts.append(L10n.c("svc.authGeneric"))
        }
        if skipped.contains(.privateKey) {
            parts.append(L10n.c("svc.noPublickeyOffered"))
        }
        if skipped.contains(.password) {
            parts.append(L10n.c("svc.noPasswordOffered"))
        }
        if let keyProblem {
            parts.append(L10n.cf("svc.keyAlsoUnusable", keyProblem))
        }
        if attempted.count > 1 {
            parts.append(L10n.c("svc.authCheckHint"))
        }
        return parts.joined(separator: " ")
    }
}
