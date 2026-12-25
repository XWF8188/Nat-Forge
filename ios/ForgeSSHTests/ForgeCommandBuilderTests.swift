import XCTest
@testable import ForgeSSH

/// 命令生成对照测试：期望值逐字来自站点生成器 site/index.html 的
/// buildCommand/render 逻辑（同一组输入在站点生成的命令）。
final class ForgeCommandBuilderTests: XCTestCase {
    private let raw = "https://raw.githubusercontent.com/XWF8188/tunnel-forge/main/install/"

    func testVlessXHTTP() {
        var config = ForgeConfig()
        config.vless.name = "NL-01"
        config.vless.domain = "node.example.com"
        config.vless.internalPort = "10000"
        config.vless.path = "/xhttp-abc123"
        config.vless.uuid = "11111111-2222-4333-8444-555555555555"
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "vless", config: config),
            "(curl -fsSL \(raw)vless-xhttp.sh || wget -qO- \(raw)vless-xhttp.sh)" +
            " | env NODE_NAME='NL-01' TUNNEL_DOMAIN='node.example.com' INTERNAL_PORT='10000'" +
            " XHTTP_PATH='/xhttp-abc123' CLIENT_UUID='11111111-2222-4333-8444-555555555555' sh"
        )
    }

    func testVlessWSFixed() {
        var config = ForgeConfig()
        config.vlessWS.domain = "ws.example.com"
        config.vlessWS.path = "/ws-abc123"
        config.vlessWS.uuid = "11111111-2222-4333-8444-555555555555"
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "vless-ws", config: config),
            "(curl -fsSL \(raw)vless-ws.sh || wget -qO- \(raw)vless-ws.sh)" +
            " | env NODE_NAME='VLESS-WS' TUNNEL_MODE='fixed' TUNNEL_DOMAIN='ws.example.com'" +
            " INTERNAL_PORT='10001' WS_PATH='/ws-abc123'" +
            " CLIENT_UUID='11111111-2222-4333-8444-555555555555' sh"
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
            "(curl -fsSL \(raw)masque.sh || wget -qO- \(raw)masque.sh)" +
            " | env NODE_NAME='MASQUE-01' MASQUE_USERNAME='surge'" +
            " PUBLIC_PORT='443' INTERNAL_PORT='443' sh"
        )
    }

    func testTrustTunnelWithHost() {
        var config = ForgeConfig()
        config.trusttunnel.publicPort = "8443"
        config.trusttunnel.internalPort = "443"
        config.trusttunnel.serverHost = "203.0.113.10"
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "trusttunnel", config: config),
            "(curl -fsSL \(raw)trusttunnel.sh || wget -qO- \(raw)trusttunnel.sh)" +
            " | env NODE_NAME='TT-01' USERNAME='surge' PUBLIC_PORT='8443'" +
            " INTERNAL_PORT='443' SERVER_HOST='203.0.113.10' sh"
        )
    }

    func testHysteria2SingleAndHop() {
        var config = ForgeConfig()
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "hysteria2", config: config),
            "(curl -fsSL \(raw)hysteria2.sh || wget -qO- \(raw)hysteria2.sh)" +
            " | env NODE_NAME='HY2-01' PUBLIC_PORT='443' INTERNAL_PORT='443' sh"
        )
        config.hysteria2.mode = "hop"
        config.hysteria2.obfs = "salamander"
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "hysteria2", config: config),
            "(curl -fsSL \(raw)hysteria2.sh || wget -qO- \(raw)hysteria2.sh)" +
            " | env NODE_NAME='HY2-01' PORT_HOPPING='1' PUBLIC_PORT_RANGE='20000-30000'" +
            " INTERNAL_PORT_RANGE='20000-30000' HOP_INTERVAL='30' OBFS='salamander' sh"
        )
    }

    func testTuic() {
        var config = ForgeConfig()
        config.tuic.publicPort = "8443"
        config.tuic.internalPort = "443"
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "tuic", config: config),
            "(curl -fsSL \(raw)tuic.sh || wget -qO- \(raw)tuic.sh)" +
            " | env NODE_NAME='TUIC-01' PUBLIC_PORT='8443' INTERNAL_PORT='443' sh"
        )
    }

    func testAnyTLS() {
        let config = ForgeConfig()
        XCTAssertEqual(
            ForgeCommandBuilder.deployCommand(protocolID: "anytls", config: config),
            "(curl -fsSL \(raw)anytls.sh || wget -qO- \(raw)anytls.sh)" +
            " | env NODE_NAME='ANYTLS-01' PUBLIC_PORT='443' INTERNAL_PORT='443' sh"
        )
    }

    func testInfoAndUninstall() {
        XCTAssertEqual(
            ForgeCommandBuilder.infoCommand(code: "all"),
            "(curl -fsSL \(raw)info.sh || wget -qO- \(raw)info.sh) | env CODE='all' sh"
        )
        XCTAssertEqual(
            ForgeCommandBuilder.infoCommand(code: "masque"),
            "(curl -fsSL \(raw)info.sh || wget -qO- \(raw)info.sh) | env CODE='masque' sh"
        )
        // App 已做二次确认，卸载带 FORCE=1 跳过脚本终端确认
        XCTAssertEqual(
            ForgeCommandBuilder.uninstallCommand(protocolID: "tuic"),
            "(curl -fsSL \(raw)uninstall.sh || wget -qO- \(raw)uninstall.sh)" +
            " | env PROTOCOL='tuic' FORCE='1' sh"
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
