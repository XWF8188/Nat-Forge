import XCTest
@testable import NatSSH

/// 节点配置提取：空地址（scheme 后无内容）必须过滤，正常链接保留。
final class NodeLineExtractorTests: XCTestCase {
    func testEmptyLinksFiltered() {
        let log = """
        tt://
        hysteria2://
        anytls://
        tuic://
        vless://
        tt://?
        """
        XCTAssertEqual(NodeLineExtractor.extract(from: log), [])
    }

    func testRealLinksKept() {
        let log = """
        tt://
        tt://?AAECARR0cnVzdHR1bm5lbC5pbnRlcm5hbA==
        hysteria2://
        hysteria2://pass@161.33.32.195:55135/?insecure=1&sni=hysteria.internal#node
        anytls://secret@161.33.32.195:55136/?sni=anytls.internal&insecure=1#node
        vless://11111111-2222-4333-8444-555555555555@ws.example.com:443?path=%2Fws-abc#node
        """
        let lines = NodeLineExtractor.extract(from: log)
        XCTAssertEqual(lines.count, 4)
        XCTAssertFalse(lines.contains("tt://"))
        XCTAssertFalse(lines.contains("hysteria2://"))
        XCTAssertTrue(lines.contains { $0.hasPrefix("tt://?AAEC") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("hysteria2://pass@") })
    }

    /// 七协议 info 输出样本：Surge 行与链接双通道，MASQUE 只有 Surge 行。
    func testSevenProtocolInfoOutput() {
        let log = """
        韩国-MASQUE = masque, 203.0.113.10, 55135, sni=masque.internal, username=surge, password=p1
        韩国-TrustTunnel = trust-tunnel, 203.0.113.10, 55133, username=surge, password=p2
        tt://?AAECARR0cnVzdHR1bm5lbC5pbnRlcm5hbA==
        韩国-Hysteria2 = hysteria2, 203.0.113.10, 55136, password=p3
        hysteria2://p3@203.0.113.10:55136/?insecure=1#韩国-Hysteria2
        韩国-TUIC = tuic-v5, 203.0.113.10, 55138, uuid=u1, password=p4
        tuic://u1:p4@203.0.113.10:55138?congestion_control=bbr#韩国-TUIC
        韩国-VLESS-XHTTP = vless, node.example.com, 443, username=u2, xhttp=true
        vless://u2@node.example.com:443?path=%2Fxhttp-abc&extra={"a":1}#韩国-VLESS-XHTTP
        韩国-VLESS-WS = vless, ws.example.com, 443, username=u3, ws=true
        vless://u3@ws.example.com:443?path=%2Fws-abc#韩国-VLESS-WS
        韩国-AnyTLS = anytls, 203.0.113.10, 55139, password=p5
        anytls://p5@203.0.113.10:55139/?sni=anytls.internal#韩国-AnyTLS
        韩国-MASQUE = masque, 203.0.113.10, 55135, sni=masque.internal, username=surge, password=p1
        """
        let lines = NodeLineExtractor.extract(from: log)
        // 7 条 Surge 行 + 6 条链接（MASQUE 无链接），重复 MASQUE 行去重
        XCTAssertEqual(lines.count, 13)
        XCTAssertTrue(lines.contains { $0.hasPrefix("韩国-MASQUE = masque,") })
        XCTAssertEqual(NodeLineExtractor.annotate(lines[0]), "masque · 韩国-MASQUE")
        // vless extra 的 {} 不截断
        XCTAssertTrue(lines.contains { $0.contains("extra={\"a\":1}") })
    }

    func testAnnotateLink() {
        XCTAssertEqual(
            NodeLineExtractor.annotate("tuic://u:p@host:443#韩国-TUIC"),
            "tuic · 韩国-TUIC")
    }

    func testCRLFExtraction() {
        // CRLF 日志：行尾 \r 必须剥掉，Surge 行与链接都不带 \r
        let log = "韩国-MASQUE = masque, 203.0.113.10, 55135, password=p1\r\n"
            + "tuic://u1:p4@203.0.113.10:55138?congestion_control=bbr#韩国-TUIC\r\n"
            + "  韩国-AnyTLS = anytls, 203.0.113.10, 55139, password=p5\r\n"
        let lines = NodeLineExtractor.extract(from: log)
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines.allSatisfy { !$0.contains("\r") })
        XCTAssertEqual(NodeLineExtractor.annotate(lines[0]), "masque · 韩国-MASQUE")
    }

    func testAlreadyInstalledDetector() {
        // 结构化标记行 + 退出码 3 双条件才算已装过
        XCTAssertTrue(AlreadyInstalledDetector.isAlreadyInstalled(
            log: "[已连接]\nERROR ALREADY_EXISTS /etc/volto/config.toml（已有实例）\n",
            exitCode: 3))
        XCTAssertTrue(AlreadyInstalledDetector.isAlreadyInstalled(
            log: "ERROR ALREADY_EXISTS\r\n", exitCode: 3))
        // 子串出现在任意位置不触发
        XCTAssertFalse(AlreadyInstalledDetector.isAlreadyInstalled(
            log: "节点名 ALREADY_EXISTS-01 = masque, 203.0.113.10\n", exitCode: 3))
        XCTAssertFalse(AlreadyInstalledDetector.isAlreadyInstalled(
            log: "说明：ERROR ALREADY_EXISTS 表示已装过\n", exitCode: 3))
        // 退出码不是 3 不触发
        XCTAssertFalse(AlreadyInstalledDetector.isAlreadyInstalled(
            log: "ERROR ALREADY_EXISTS /etc/volto/config.toml\n", exitCode: 1))
        XCTAssertFalse(AlreadyInstalledDetector.isAlreadyInstalled(
            log: "ERROR ALREADY_EXISTS /etc/volto/config.toml\n", exitCode: nil))
    }
}
