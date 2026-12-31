import XCTest
@testable import NatSSH

final class ForgePresetStoreTests: XCTestCase {

    /// 每台服务器一份预设：存 A 不影响 B，读回来各是各的。
    func testPresetsAreIsolatedPerServer() {
        var a = ServerProfile(); a.host = "192.0.2.1"
        var b = ServerProfile(); b.host = "192.0.2.2"
        defer {
            ForgePresetStore.delete(serverID: a.id)
            ForgePresetStore.delete(serverID: b.id)
        }

        var configA = ForgeConfig(); configA.masque.name = "大阪"
        var configB = ForgeConfig(); configB.masque.name = "洛杉矶"
        ForgePresetStore.save(configA, server: a)
        ForgePresetStore.save(configB, server: b)

        XCTAssertEqual(ForgePresetStore.load(server: a).masque.name, "大阪")
        XCTAssertEqual(ForgePresetStore.load(server: b).masque.name, "洛杉矶")

        configA.masque.name = "大阪改"
        ForgePresetStore.save(configA, server: a)
        XCTAssertEqual(ForgePresetStore.load(server: b).masque.name, "洛杉矶")
    }

    /// 服务器条目重建（新 ID、同主机地址）时，靠主机地址兜底找回预设。
    func testHostFallbackRecoversPreset() {
        var original = ServerProfile(); original.host = "192.0.2.3"
        var config = ForgeConfig(); config.selectedProtocol = "tuic"
        ForgePresetStore.save(config, server: original)
        defer { ForgePresetStore.delete(serverID: original.id) }

        var rebuilt = ServerProfile(); rebuilt.host = "192.0.2.3" // 新 UUID
        XCTAssertEqual(ForgePresetStore.load(server: rebuilt).selectedProtocol, "tuic")
    }

    /// 节点名默认：旧默认名/空名改服务器名-协议名，用户改过的不动。
    func testServerDefaultNames() {
        var config = ForgeConfig()
        config.tuic.name = "我的TUIC"
        config.anytls.name = ""
        config.applyServerDefaultNames(serverName: "韩国")
        XCTAssertEqual(config.masque.name, "韩国-MASQUE")
        XCTAssertEqual(config.trusttunnel.name, "韩国-TrustTunnel")
        XCTAssertEqual(config.hysteria2.name, "韩国-Hysteria2")
        XCTAssertEqual(config.tuic.name, "我的TUIC")
        XCTAssertEqual(config.vless.name, "韩国-VLESS-XHTTP")
        XCTAssertEqual(config.vlessWS.name, "韩国-VLESS-WS")
        XCTAssertEqual(config.anytls.name, "韩国-AnyTLS")
    }
}
