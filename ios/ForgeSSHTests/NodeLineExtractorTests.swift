import XCTest
@testable import ForgeSSH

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
}
