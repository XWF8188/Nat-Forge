import XCTest
@testable import NatSSH

/// 命令生成对照测试：env 参数逐字对照站点生成器 buildCommand/render；
/// 执行形态为 App 独有（下载临时文件再 sh，防 curl 23 噪音），
/// 与站点管道形态的差异只在外壳，env 逐字相同。
final class ForgeCommandBuilderTests: XCTestCase {
    private let raw = "https://raw.githubusercontent.com/XWF8188/Nat-Forge/main/install/"

    /// 临时文件执行外壳 + env 段拼期望命令。
    private func cmd(_ script: String, _ env: String) -> String {
        "f=$(mktemp /tmp/natforge.XXXXXX) || exit 1; "
        + "(curl -fsSL \(raw)\(script) -o \"$f\" || wget -qO \"$f\" \(raw)\(script)); rc=$?; "
        + "if [ $rc -eq 0 ]; then env \(env) sh \"$f\"; rc=$?; fi; rm -f \"$f\"; exit $rc"
    }

    func testVlessXHTTP() {
        var config = ForgeConfig()
        config.vless.name = "NL-01"
        config.vless.domain = "node.example.com"
        config.vless.internalPort = "10000"
        config.vless.path = "/xhttp-abc123"
        config.vless.uuid = "11111111-2222-4333-8444-555555555555"
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "vless", config: config),
            cmd("vless-xhttp.sh", "NODE_NAME='NL-01' TUNNEL_DOMAIN='node.example.com' INTERNAL_PORT='10000' XHTTP_PATH='/xhttp-abc123' CLIENT_UUID='11111111-2222-4333-8444-555555555555'")
        )
    }

    func testVlessWSFixed() {
        var config = ForgeConfig()
        config.vlessWS.domain = "ws.example.com"
        config.vlessWS.path = "/ws-abc123"
        config.vlessWS.uuid = "11111111-2222-4333-8444-555555555555"
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "vless-ws", config: config),
            cmd("vless-ws.sh", "NODE_NAME='VLESS-WS' TUNNEL_MODE='fixed' TUNNEL_DOMAIN='ws.example.com' INTERNAL_PORT='10001' WS_PATH='/ws-abc123' CLIENT_UUID='11111111-2222-4333-8444-555555555555'")
        )
    }

    func testVlessWSQuickOmitsDomain() {
        var config = ForgeConfig()
        config.vlessWS.mode = "quick"
        config.vlessWS.path = "/ws-abc123"
        config.vlessWS.uuid = "11111111-2222-4333-8444-555555555555"
        let cmd = ForgeCommandBuilder.deployCommand(protocolID: "vless-ws", config: config)
        XCTAssertTrue(cmd.contains("TUNNEL_MODE='quick'"))
        XCTAssertFalse(cmd.contains("TUNNEL_DOMAIN"))
    }

    func testMasqueDefaultsSkipEmptyHost() {
        let config = ForgeConfig()
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "masque", config: config),
            cmd("masque.sh", "NODE_NAME='MASQUE-01' MASQUE_USERNAME='surge' PUBLIC_PORT='443' INTERNAL_PORT='443'")
        )
    }

    func testTrustTunnelWithHost() {
        var config = ForgeConfig()
        config.trusttunnel.publicPort = "8443"
        config.trusttunnel.internalPort = "443"
        config.trusttunnel.serverHost = "203.0.113.10"
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "trusttunnel", config: config),
            cmd("trusttunnel.sh", "NODE_NAME='TT-01' USERNAME='surge' PUBLIC_PORT='8443' INTERNAL_PORT='443' SERVER_HOST='203.0.113.10'")
        )
    }

    func testHysteria2SingleAndHop() {
        var config = ForgeConfig()
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "hysteria2", config: config),
            cmd("hysteria2.sh", "NODE_NAME='HY2-01' PUBLIC_PORT='443' INTERNAL_PORT='443'")
        )
        config.hysteria2.mode = "hop"
        config.hysteria2.obfs = "salamander"
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "hysteria2", config: config),
            cmd("hysteria2.sh", "NODE_NAME='HY2-01' PORT_HOPPING='1' PUBLIC_PORT_RANGE='20000-30000' INTERNAL_PORT_RANGE='20000-30000' HOP_INTERVAL='30' OBFS='salamander'")
        )
    }

    func testTuic() {
        var config = ForgeConfig()
        config.tuic.publicPort = "8443"
        config.tuic.internalPort = "443"
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "tuic", config: config),
            cmd("tuic.sh", "NODE_NAME='TUIC-01' PUBLIC_PORT='8443' INTERNAL_PORT='443'")
        )
    }

    func testAnyTLS() {
        let config = ForgeConfig()
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "anytls", config: config),
            cmd("anytls.sh", "NODE_NAME='ANYTLS-01' PUBLIC_PORT='443' INTERNAL_PORT='443'")
        )
    }

    func testInfoAndUninstall() {
        XCTAssertEqual(
            ForgeCommandBuilder.infoCommand(code: "all"),
            cmd("info.sh", "CODE='all'")
        )
        XCTAssertEqual(
            ForgeCommandBuilder.infoCommand(code: "masque"),
            cmd("info.sh", "CODE='masque'")
        )
        // App 已做二次确认，卸载带 FORCE=1 跳过脚本终端确认
        XCTAssertEqual(
            ForgeCommandBuilder.uninstallCommand(protocolID: "tuic"),
            cmd("uninstall.sh", "PROTOCOL='tuic' FORCE='1'")
        )
    }

    func testShellQuoteEscapesInjection() {
        let evil = "a'; rm -rf /; echo $(id) `whoami`"
        XCTAssertEqual(
            ForgeCommandBuilder.shellQuoted(evil),
            "'a'\\''; rm -rf /; echo $(id) `whoami`'"
        )
    }

    func testTokenNeverInCommand() {
        // 命令生成器根本不接受 token 参数；固定隧道命令里不应出现 TUNNEL_TOKEN
        var config = ForgeConfig()
        config.vless.domain = "node.example.com"
        config.fillGeneratedFields(for: "vless")
        let cmd = ForgeCommandBuilder.deployCommand(protocolID: "vless", config: config)
        XCTAssertFalse(cmd.contains("TUNNEL_TOKEN"))
        XCTAssertTrue(ForgeCatalog.protocol(id: "vless").needsTunnelToken(config: config))
        config.vlessWS.mode = "quick"
        XCTAssertFalse(ForgeCatalog.protocol(id: "vless-ws").needsTunnelToken(config: config))
    }

    func testGeneratedFieldsFilled() {
        var config = ForgeConfig()
        config.fillGeneratedFields(for: "vless")
        XCTAssertTrue(config.vless.path.hasPrefix("/xhttp-"))
        XCTAssertEqual(config.vless.path.count, "/xhttp-".count + 16)
        XCTAssertFalse(config.vless.uuid.isEmpty)
        config.fillGeneratedFields(for: "vless-ws")
        XCTAssertTrue(config.vlessWS.path.hasPrefix("/ws-"))
    }

    func testValidation() {
        var config = ForgeConfig()
        XCTAssertNotNil(config.validationError(for: "vless")) // 域名未填
        config.vless.domain = "node.example.com"
        XCTAssertNil(config.validationError(for: "vless"))
        config.masque.publicPort = "99999"
        XCTAssertNotNil(config.validationError(for: "masque"))
        config.hysteria2.mode = "hop"
        config.hysteria2.publicRange = "30000-20000"
        XCTAssertNotNil(config.validationError(for: "hysteria2"))
    }
}
