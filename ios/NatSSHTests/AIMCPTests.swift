import XCTest
@testable import NatSSH

final class AIMCPTests: XCTestCase {

    private func server(_ name: String) -> AIMCPServerConfig {
        AIMCPServerConfig(name: name, url: "https://example.com/mcp")
    }
    private func tool(_ name: String, schema: String = #"{"type":"object","properties":{"q":{"type":"string"}},"required":["q"]}"#) -> AIMCPTool {
        AIMCPTool(name: name, description: "desc \(name)", inputSchemaJSON: schema)
    }

    // MARK: - JSON-RPC 编码

    func testInitializeRequestEncoding() throws {
        let data = try AIMCPJSONRPC.requestData(
            id: 1, method: "initialize",
            params: AIMCPJSONRPC.initializeParams(clientVersion: "1.0.4"))
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(obj["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(obj["id"] as? Int, 1)
        XCTAssertEqual(obj["method"] as? String, "initialize")
        let params = try XCTUnwrap(obj["params"] as? [String: Any])
        XCTAssertEqual(params["protocolVersion"] as? String, AIMCPJSONRPC.protocolVersion)
        let clientInfo = try XCTUnwrap(params["clientInfo"] as? [String: Any])
        XCTAssertEqual(clientInfo["name"] as? String, "NatSSH")
        XCTAssertEqual(clientInfo["version"] as? String, "1.0.4")
        XCTAssertNotNil(params["capabilities"])
    }

    func testToolsCallAndNotificationEncoding() throws {
        let data = try AIMCPJSONRPC.requestData(
            id: 7, method: "tools/call",
            params: ["name": "search", "arguments": ["q": "hi"]])
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let params = try XCTUnwrap(obj["params"] as? [String: Any])
        XCTAssertEqual(params["name"] as? String, "search")
        XCTAssertEqual((params["arguments"] as? [String: Any])?["q"] as? String, "hi")

        let note = try AIMCPJSONRPC.notificationData(method: "notifications/initialized")
        let noteObj = try XCTUnwrap(JSONSerialization.jsonObject(with: note) as? [String: Any])
        XCTAssertEqual(noteObj["method"] as? String, "notifications/initialized")
        XCTAssertNil(noteObj["id"], "通知不带 id")
    }

    // MARK: - JSON-RPC 解码（JSON / SSE / error）

    func testParseJSONResult() throws {
        let body = #"{"jsonrpc":"2.0","id":2,"result":{"tools":[]}}"#
        let result = try AIMCPJSONRPC.parseResult(
            data: Data(body.utf8), contentType: "application/json", expectedID: 2)
        XCTAssertNotNil(result["tools"])
    }

    func testParseErrorThrowsWithCode() {
        let body = #"{"jsonrpc":"2.0","id":3,"error":{"code":-32602,"message":"bad params"}}"#
        XCTAssertThrowsError(try AIMCPJSONRPC.parseResult(
            data: Data(body.utf8), contentType: "application/json", expectedID: 3)) { error in
            // 错误文案随界面语言（8 语），断言只认语言无关部分：服务器 message
            // 原样透传 + code 数字（负号字形/千分位随 locale 可能不同，只比数字串）。
            // 失败时把实际文案打出来，方便定位是格式问题还是透传问题。
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("bad params"), text)
            XCTAssertTrue(text.filter(\.isNumber).contains("32602"), text)
        }
    }

    func testParseSSEResultSkipsNotificationsAndOtherIDs() throws {
        let sse = """
        event: message
        data: {"jsonrpc":"2.0","method":"notifications/progress","params":{}}

        : keep-alive comment
        data: {"jsonrpc":"2.0","id":99,"result":{"other":true}}

        data: {"jsonrpc":"2.0","id":4,
        data: "result":{"tools":[{"name":"search"}]}}

        """
        let result = try AIMCPJSONRPC.parseResult(
            data: Data(sse.utf8), contentType: "text/event-stream", expectedID: 4)
        let page = AIMCPJSONRPC.parseToolsPage(result: result)
        XCTAssertEqual(page.tools.map(\.name), ["search"])
        XCTAssertNil(page.nextCursor)
    }

    func testParseSSEWithoutContentTypeFallback() throws {
        let sse = "data: {\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"ok\":true}}\n\n"
        let result = try AIMCPJSONRPC.parseResult(
            data: Data(sse.utf8), contentType: nil, expectedID: 1)
        XCTAssertEqual(result["ok"] as? Bool, true)
    }

    func testParseGarbageThrows() {
        XCTAssertThrowsError(try AIMCPJSONRPC.parseResult(
            data: Data("<html>nope</html>".utf8),
            contentType: "text/html", expectedID: 1))
    }

    // MARK: - tools/list 分页解析 / tools/call 结果

    func testToolsPageCursorAndSchemaPassthrough() {
        let result: [String: Any] = [
            "tools": [
                ["name": "search", "description": "搜",
                 "inputSchema": ["type": "object",
                                 "properties": ["q": ["type": "string"]]]],
                ["description": "没名字，跳过"],
            ],
            "nextCursor": "page2",
        ]
        let page = AIMCPJSONRPC.parseToolsPage(result: result)
        XCTAssertEqual(page.tools.count, 1)
        XCTAssertEqual(page.nextCursor, "page2")
        XCTAssertTrue(page.tools[0].inputSchemaJSON.contains("\"q\""))
    }

    func testCallResultTextAndIsError() {
        let ok: [String: Any] = ["content": [
            ["type": "text", "text": "结果一"],
            ["type": "image", "data": "xxx", "mimeType": "image/png"],
        ]]
        let text = AIMCPJSONRPC.callResultText(result: ok)
        XCTAssertTrue(text.contains("结果一"))
        XCTAssertTrue(text.contains("不显示图片"))
        XCTAssertFalse(AIToolCardLogic.isFailureResult(text))

        let bad: [String: Any] = ["isError": true,
                                  "content": [["type": "text", "text": "炸了"]]]
        let badText = AIMCPJSONRPC.callResultText(result: bad)
        XCTAssertTrue(badText.hasPrefix("[失败]"))
        XCTAssertTrue(AIToolCardLogic.isFailureResult(badText))
    }

    func testParseArguments() throws {
        XCTAssertTrue(try AIMCPJSONRPC.parseArguments("").isEmpty)
        XCTAssertEqual(try AIMCPJSONRPC.parseArguments(#"{"q":"x"}"#)["q"] as? String, "x")
        XCTAssertThrowsError(try AIMCPJSONRPC.parseArguments("[1,2]"))
        XCTAssertThrowsError(try AIMCPJSONRPC.parseArguments("not json"))
        XCTAssertEqual(AIMCPJSONRPC.prettyArguments(""), "{}")
        XCTAssertTrue(AIMCPJSONRPC.prettyArguments(#"{"b":1,"a":2}"#).contains("\"a\""))
    }

    // MARK: - 工具名映射

    func testExposedNameSanitizeAndPrefix() {
        XCTAssertEqual(AIMCPToolNaming.exposedName(serverName: "My Server", toolName: "web.search"),
                       "mcp_My_Server_web_search")
        XCTAssertEqual(AIMCPToolNaming.exposedName(serverName: "工具箱", toolName: "搜索"),
                       "mcp_server_tool", "非 ASCII 全清洗掉时用兜底名")
        XCTAssertEqual(AIMCPToolNaming.exposedName(serverName: "a--b", toolName: "x_y-z"),
                       "mcp_a--b_x_y-z")
    }

    func testExposedNameTruncatesTo64WithHash() {
        let long = AIMCPToolNaming.exposedName(
            serverName: String(repeating: "s", count: 40),
            toolName: String(repeating: "t", count: 40))
        XCTAssertLessThanOrEqual(long.count, 64)
        XCTAssertTrue(long.range(of: #"^[a-zA-Z0-9_-]{1,64}$"#,
                                 options: .regularExpression) != nil)
        // 同输入同输出（确定性），不同长名哈希不同
        XCTAssertEqual(long, AIMCPToolNaming.exposedName(
            serverName: String(repeating: "s", count: 40),
            toolName: String(repeating: "t", count: 40)))
        XCTAssertNotEqual(long, AIMCPToolNaming.exposedName(
            serverName: String(repeating: "s", count: 40),
            toolName: String(repeating: "u", count: 40)))
    }

    func testResolveDedupesCollisions() {
        let a = server("box")
        let b = server("box!")   // 清洗后同名
        let resolved = AIMCPToolNaming.resolve([
            (server: a, tool: tool("search")),
            (server: b, tool: tool("search")),
            (server: a, tool: tool("search")),
        ])
        XCTAssertEqual(resolved.map(\.exposedName),
                       ["mcp_box_search", "mcp_box_search_2", "mcp_box_search_3"])
        XCTAssertEqual(Set(resolved.map(\.exposedName)).count, 3)
        XCTAssertEqual(resolved[0].sourceLabel, "MCP · box / search")
    }

    // MARK: - 三协议工具定义

    func testToolDefinitionsAllProtocols() {
        let resolved = AIMCPToolNaming.resolve([(server: server("box"), tool: tool("search"))])

        let openAI = AIMCPToolDefinitions.openAI(resolved)
        let fn = openAI[0]["function"] as? [String: Any]
        XCTAssertEqual(fn?["name"] as? String, "mcp_box_search")
        XCTAssertTrue((fn?["description"] as? String ?? "").contains("[MCP · box]"))
        let params = fn?["parameters"] as? [String: Any]
        XCTAssertEqual(params?["type"] as? String, "object")
        XCTAssertNotNil((params?["properties"] as? [String: Any])?["q"], "inputSchema 透传")

        let anthropic = AIMCPToolDefinitions.anthropic(resolved)
        XCTAssertEqual(anthropic[0]["name"] as? String, "mcp_box_search")
        XCTAssertEqual((anthropic[0]["input_schema"] as? [String: Any])?["type"] as? String,
                       "object")

        let responses = AIMCPToolDefinitions.responses(resolved)
        XCTAssertEqual(responses[0]["type"] as? String, "function")
        XCTAssertEqual(responses[0]["name"] as? String, "mcp_box_search")
        XCTAssertNotNil(responses[0]["parameters"])
    }

    func testSchemaFallbackWhenMissingOrInvalid() {
        let noSchema = AIMCPTool(name: "x", description: "", inputSchemaJSON: "not json")
        let schema = AIMCPToolDefinitions.schemaObject(noSchema)
        XCTAssertEqual(schema["type"] as? String, "object")
        XCTAssertNotNil(schema["properties"])
        let noType = AIMCPTool(name: "x", description: "",
                               inputSchemaJSON: #"{"properties":{"a":{"type":"string"}}}"#)
        XCTAssertEqual(AIMCPToolDefinitions.schemaObject(noType)["type"] as? String, "object")
    }

    func testToolNamesIncludeMCPWithoutDuplicates() {
        let resolved = AIMCPToolNaming.resolve([
            (server: server("box"), tool: tool("search")),
            (server: server("box"), tool: tool("fetch")),
        ])
        for kind in AIProtocolKind.allCases {
            let names = AIClient.toolNames(
                protocolKind: kind, toolsEnabled: true, browserEnabled: true,
                memoryEnabled: true, skillCreatorEnabled: true, mcpTools: resolved)
            XCTAssertTrue(names.contains("mcp_box_search"), "\(kind)")
            XCTAssertTrue(names.contains("mcp_box_fetch"), "\(kind)")
            XCTAssertEqual(names.count, Set(names).count, "\(kind) 工具名不重复")
        }
    }

    // MARK: - Plan 模式不含 MCP 工具

    func testPlanModeExcludesMCPTools() {
        let resolved = AIMCPToolNaming.resolve([(server: server("box"), tool: tool("search"))])
        XCTAssertTrue(AIMCPLogic.toolsForTurn(planMode: true, resolved: resolved).isEmpty)
        XCTAssertEqual(AIMCPLogic.toolsForTurn(planMode: false, resolved: resolved).count, 1)
        // Plan 模式发给模型的工具名里没有 mcp_ 开头的
        for kind in AIProtocolKind.allCases {
            let names = AIClient.toolNames(
                protocolKind: kind, toolsEnabled: false, browserEnabled: false,
                memoryEnabled: false, skillCreatorEnabled: false,
                mcpTools: AIMCPLogic.toolsForTurn(planMode: true, resolved: resolved))
            XCTAssertFalse(names.contains { $0.hasPrefix("mcp_") }, "\(kind)")
        }
        // 系统提示词 Plan 模式不提 MCP，非 Plan 只带服务器名不带地址/令牌
        let planPrompt = AISystemPromptBuilder.build(
            userPrompt: "", replyLanguage: "自动", planMode: true,
            browserEnabled: false, serverName: nil, skills: [],
            mcpServerNames: ["box"], extra: nil)
        XCTAssertFalse(planPrompt.contains("MCP 工具已启用"))
        let prompt = AISystemPromptBuilder.build(
            userPrompt: "", replyLanguage: "自动", planMode: false,
            browserEnabled: false, serverName: nil, skills: [],
            mcpServerNames: ["box"], extra: nil)
        XCTAssertTrue(prompt.contains("box"))
        XCTAssertFalse(prompt.contains("example.com"))
    }

    // MARK: - 正常聊天模式默认不拉 MCP，技能调用锁定工具模式

    func testSkillRequiresMCPMarkers() {
        XCTAssertTrue(AIMCPLogic.skillRequiresMCP(.callMuse))
        XCTAssertFalse(AIMCPLogic.skillRequiresMCP(.skillCreator))
        let surge = AISkill(name: "surge-check", description: "看 Surge 状态",
                            instructions: "用 Surge 的工具查策略组")
        XCTAssertTrue(AIMCPLogic.skillRequiresMCP(surge))
        let customMCP = AISkill(name: "weather", description: "查天气",
                                instructions: "调用 MCP 服务器的 weather 工具")
        XCTAssertTrue(AIMCPLogic.skillRequiresMCP(customMCP))
        let upper = AISkill(name: "ops", description: "OPS",
                            instructions: "Use SURGE via MCP")
        XCTAssertTrue(AIMCPLogic.skillRequiresMCP(upper))
        let writing = AISkill(name: "polish", description: "润色文字",
                              instructions: "把用户给的文字改得更通顺，不要改原意")
        XCTAssertFalse(AIMCPLogic.skillRequiresMCP(writing))
        // 词边界：museum/surgeon 类普通词不误触发
        let museum = AISkill(name: "museum-guide", description: "博物馆导览",
                             instructions: "介绍 museum 展品，提到 surgeon 也不触发")
        XCTAssertFalse(AIMCPLogic.skillRequiresMCP(museum))
        // 下划线/连字符是边界：mcp_ 前缀与联动桥工具名命中
        let prefixed = AISkill(name: "bridge", description: "联动",
                               instructions: "找 mcp_ 开头的工具，调用 check_task_result 查结果")
        XCTAssertTrue(AIMCPLogic.skillRequiresMCP(prefixed))
        let sendTask = AISkill(name: "delegate", description: "转交任务",
                               instructions: "用 send_task_to_muse 发送")
        XCTAssertTrue(AIMCPLogic.skillRequiresMCP(sendTask))
        // 纯中文不写明 MCP/Surge/Muse：不触发（名实可预期）
        let chineseOnly = AISkill(name: "呼叫助手", description: "转交任务",
                                  instructions: "把任务转交给另一个助手处理")
        XCTAssertFalse(AIMCPLogic.skillRequiresMCP(chineseOnly))
    }

    func testShouldLoadMCPDecision() {
        // 新聊天普通消息：不拉
        XCTAssertFalse(AIMCPLogic.shouldLoadMCP(
            planMode: false, toolModeEnabled: false,
            skillRequiresMCP: false, hasEnabledServers: true))
        // 显式调用需 MCP 的技能：拉
        XCTAssertTrue(AIMCPLogic.shouldLoadMCP(
            planMode: false, toolModeEnabled: false,
            skillRequiresMCP: true, hasEnabledServers: true))
        // 已锁定工具模式后普通消息：继续拉
        XCTAssertTrue(AIMCPLogic.shouldLoadMCP(
            planMode: false, toolModeEnabled: true,
            skillRequiresMCP: false, hasEnabledServers: true))
        // Plan 模式：锁定/技能调用都不拉
        XCTAssertFalse(AIMCPLogic.shouldLoadMCP(
            planMode: true, toolModeEnabled: true,
            skillRequiresMCP: true, hasEnabledServers: true))
        // 无已启用服务器：不拉
        XCTAssertFalse(AIMCPLogic.shouldLoadMCP(
            planMode: false, toolModeEnabled: true,
            skillRequiresMCP: true, hasEnabledServers: false))
        // 成功才锁：技能调用且 fetch 拿到工具才锁定
        XCTAssertTrue(AIMCPLogic.nextToolMode(
            current: false, skillInvoked: true, fetchSucceededWithTools: true))
        // fetch 失败/无工具：不锁定，下次再调用技能重试
        XCTAssertFalse(AIMCPLogic.nextToolMode(
            current: false, skillInvoked: true, fetchSucceededWithTools: false))
        // 普通轮/普通技能不锁定
        XCTAssertFalse(AIMCPLogic.nextToolMode(
            current: false, skillInvoked: false, fetchSucceededWithTools: true))
        // 已锁定保持：后续轮 fetch 失败不自动解锁
        XCTAssertTrue(AIMCPLogic.nextToolMode(
            current: true, skillInvoked: false, fetchSucceededWithTools: false))
        XCTAssertTrue(AIMCPLogic.nextToolMode(
            current: true, skillInvoked: true, fetchSucceededWithTools: false))
    }

    func testConversationToolModeDefaultAndLegacyDecode() throws {
        XCTAssertFalse(AIConversation().mcpToolModeEnabled)
        let legacy = #"{"title":"旧聊天","messages":[]}"#
        let decoded = try JSONDecoder().decode(
            AIConversation.self, from: Data(legacy.utf8))
        XCTAssertFalse(decoded.mcpToolModeEnabled)
        var locked = AIConversation()
        locked.mcpToolModeEnabled = true
        let roundTrip = try JSONDecoder().decode(
            AIConversation.self, from: JSONEncoder().encode(locked))
        XCTAssertTrue(roundTrip.mcpToolModeEnabled)
    }

    func testSystemPromptMCPModeWording() {
        // 正常聊天模式：明说未加载、需技能调用开启，不写已启用
        let normal = AISystemPromptBuilder.build(
            userPrompt: "", replyLanguage: "自动", planMode: false,
            browserEnabled: false, serverName: nil, skills: [.callMuse],
            mcpServerNames: [], mcpToolModeEnabled: false, extra: nil)
        XCTAssertTrue(normal.contains("正常聊天模式"))
        XCTAssertTrue(normal.contains("MCP 工具默认未加载"))
        XCTAssertTrue(normal.contains("/call-muse"))
        XCTAssertFalse(normal.contains("MCP 工具已启用"))
        // 工具模式已锁定但本轮无可用工具：明说不可用
        let lockedNoTools = AISystemPromptBuilder.build(
            userPrompt: "", replyLanguage: "自动", planMode: false,
            browserEnabled: false, serverName: nil, skills: [],
            mcpServerNames: [], mcpToolModeEnabled: true, extra: nil)
        XCTAssertTrue(lockedNoTools.contains("没有可用的 MCP 工具"))
        XCTAssertFalse(lockedNoTools.contains("MCP 工具已启用"))
        // 工具模式且有服务器：写已启用服务器名
        let locked = AISystemPromptBuilder.build(
            userPrompt: "", replyLanguage: "自动", planMode: false,
            browserEnabled: false, serverName: nil, skills: [],
            mcpServerNames: ["Muse"], mcpToolModeEnabled: true, extra: nil)
        XCTAssertTrue(locked.contains("MCP 工具已启用"))
        XCTAssertTrue(locked.contains("Muse"))
    }

    // MARK: - 配置校验 / 令牌不进 JSON

    func testServerValidation() {
        XCTAssertNotNil(AIMCPValidation.error(name: " ", url: "https://x.example/mcp",
                                              existing: []))
        XCTAssertNotNil(AIMCPValidation.error(name: "a", url: "ftp://x.example/mcp",
                                              existing: []))
        XCTAssertNotNil(AIMCPValidation.error(name: "a", url: "https://",
                                              existing: []))
        XCTAssertNil(AIMCPValidation.error(name: "a", url: "http://192.168.1.10:8080/mcp",
                                           existing: []),
                     "私网 http 放行（Wen 批准，未加密靠私网+令牌）")
        XCTAssertNotNil(AIMCPValidation.error(name: "a", url: "http://example.com/mcp",
                                              existing: []),
                        "公网 http 仍拒绝")
        XCTAssertNil(AIMCPValidation.error(name: "a", url: "https://192.168.1.10:8080/mcp",
                                           existing: []))
        let existing = [server("Box")]
        XCTAssertNotNil(AIMCPValidation.error(name: "box", url: "https://y.example/mcp",
                                              existing: existing), "同名不分大小写拒绝")
        XCTAssertNil(AIMCPValidation.error(name: "box", url: "https://y.example/mcp",
                                           existing: existing,
                                           excludingID: existing[0].id), "编辑自身不算重名")
    }

    func testServerConfigJSONHasNoToken() throws {
        let data = try JSONEncoder().encode([server("box")])
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.lowercased().contains("token"))
        let decoded = try JSONDecoder().decode([AIMCPServerConfig].self, from: data)
        XCTAssertEqual(decoded.first?.name, "box")
        XCTAssertEqual(decoded.first?.isEnabled, true)
    }

    func testToolMessageSourceRoundTrip() throws {
        var message = AIMessage(role: .tool, content: "ok", toolName: "mcp_box_search",
                                toolCommand: "{}", toolSucceeded: true,
                                toolSource: "MCP · box / search")
        let data = try JSONEncoder().encode(message)
        message = try JSONDecoder().decode(AIMessage.self, from: data)
        XCTAssertEqual(message.toolSource, "MCP · box / search")
        // 旧 JSON 无 toolSource 仍能解
        let old = #"{"role":"tool","content":"ok","toolName":"execute_script"}"#
        let decoded = try JSONDecoder().decode(AIMessage.self, from: Data(old.utf8))
        XCTAssertNil(decoded.toolSource)
    }

    // MARK: - 参数出站脱敏

    func testRedactJSONArgumentsSensitiveKeysRecursive() throws {
        let json = #"{"q":"hello","password":"hunter2","nested":{"apiKey":"abc123","list":[{"token":"t-1"},"plain",{"uuid":"123e4567-e89b-12d3-a456-426614174000"}]},"count":3,"flag":true}"#
        let result = AISecretRedactor.redactJSONArguments(json)
        XCTAssertFalse(result.json.contains("hunter2"))
        XCTAssertFalse(result.json.contains("abc123"))
        XCTAssertFalse(result.json.contains("t-1"))
        XCTAssertFalse(result.json.contains("123e4567"))
        XCTAssertTrue(result.json.contains("hello"), "普通参数保留")
        XCTAssertTrue(result.json.contains("plain"))
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(result.json.utf8)) as? [String: Any])
        XCTAssertEqual(obj["password"] as? String, "***")
        XCTAssertEqual(obj["count"] as? Int, 3, "数字原样")
        XCTAssertEqual(obj["flag"] as? Bool, true, "布尔原样")
        XCTAssertGreaterThanOrEqual(result.count, 4)
    }

    func testRedactJSONArgumentsStringValuesAndKnownSecrets() {
        // 非敏感键的字符串值也要过脱敏：已知凭据精确打码 + 格式打码
        let json = #"{"note":"the deploy uuid is my-node-uuid-42 ok","link":"vless://abc@host.example:443?x=1","author":"wen","monkey":"banana"}"#
        let result = AISecretRedactor.redactJSONArguments(
            json, knownSecrets: ["my-node-uuid-42"])
        XCTAssertFalse(result.json.contains("my-node-uuid-42"))
        XCTAssertFalse(result.json.contains("vless://abc@"), "节点链接凭据打掉")
        XCTAssertTrue(result.json.contains("wen"), "author 不是敏感键，不误伤")
        XCTAssertTrue(result.json.contains("banana"), "monkey 不是敏感键，不误伤")
        XCTAssertGreaterThanOrEqual(result.count, 2)
    }

    func testRedactJSONArgumentsDeployFieldsAndNonStringSensitive() {
        let json = #"{"uuid":"u-1","subId":"s-1","agk":"k-1","auth":{"user":"x","pass":"y"},"sessionId":12345}"#
        let result = AISecretRedactor.redactJSONArguments(json)
        for secret in ["u-1", "s-1", "k-1", "\"y\"", "12345"] {
            XCTAssertFalse(result.json.contains(secret), "应打码: \(secret) -> \(result.json)")
        }
        XCTAssertEqual(result.count, 5)
    }

    func testRedactJSONArgumentsInvalidJSONWholeString() {
        let result = AISecretRedactor.redactJSONArguments(
            "not json password=hunter2", knownSecrets: [])
        XCTAssertFalse(result.json.contains("hunter2"), "非法 JSON 整串脱敏")
        XCTAssertThrowsError(try AIMCPJSONRPC.parseArguments(result.json),
                             "脱敏后仍非法，后续解析失败不发送")
        XCTAssertEqual(AISecretRedactor.redactJSONArguments("").json, "{}")
        XCTAssertEqual(AISecretRedactor.redactJSONArguments("  ").count, 0)
    }

    func testPresetStoreAllKnownSecretsScansAllPresets() throws {
        let suite = "aimcp-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var a = ForgeConfig(); a.vless.uuid = "uuid-a"; a.vlessWS.uuid = "uuid-ws"
        var b = ForgeConfig(); b.vless.uuid = "uuid-a"
        defaults.set(try JSONEncoder().encode(a),
                     forKey: "forgePreset.v2.\(UUID().uuidString)")
        defaults.set(try JSONEncoder().encode(b),
                     forKey: "forgePreset.v1.host.example:22")
        defaults.set(Data("garbage".utf8), forKey: "forgePreset.v2.broken")
        defaults.set("uuid-a", forKey: "unrelated.key")
        XCTAssertEqual(ForgePresetStore.allKnownSecrets(defaults: defaults),
                       ["uuid-a", "uuid-ws"], "全部预设扫、去重、坏数据跳过")
    }

    // MARK: - 工具清单指纹 / 门禁

    func testToolFingerprintStableAcrossOrderAndKeyOrder() {
        let a = AIMCPTool(name: "search", description: "搜",
                          inputSchemaJSON: #"{"type":"object","properties":{"q":{"type":"string"}}}"#,
                          annotationsJSON: #"{"readOnlyHint":true}"#)
        let b = AIMCPTool(name: "fetch", description: "取",
                          inputSchemaJSON: #"{"properties":{},"type":"object"}"#)
        let reordered = AIMCPTool(
            name: "search", description: "搜",
            inputSchemaJSON: #"{ "properties" : { "q" : { "type" : "string" } }, "type" : "object" }"#,
            annotationsJSON: #"{ "readOnlyHint" : true }"#)
        XCTAssertEqual(AIMCPToolFingerprint.fingerprint(for: [a, b]),
                       AIMCPToolFingerprint.fingerprint(for: [b, reordered]),
                       "工具顺序/JSON 键序/空白不影响指纹")
        XCTAssertEqual(AIMCPToolFingerprint.fingerprint(for: [a]).count, 64, "SHA256 十六进制")
    }

    func testToolFingerprintChangesOnAnyDefinitionChange() {
        let base = tool("search")
        let fp = AIMCPToolFingerprint.fingerprint(for: [base])
        var renamed = base; renamed.name = "search2"
        var redescribed = base; redescribed.description = "换了描述"
        var reschema = base
        reschema.inputSchemaJSON = #"{"type":"object","properties":{"q":{"type":"number"}}}"#
        var annotated = base; annotated.annotationsJSON = #"{"readOnlyHint":true}"#
        for changed in [renamed, redescribed, reschema, annotated] {
            XCTAssertNotEqual(AIMCPToolFingerprint.fingerprint(for: [changed]), fp)
        }
        XCTAssertNotEqual(AIMCPToolFingerprint.fingerprint(for: [base, tool("extra")]), fp,
                          "增删工具变指纹")
        XCTAssertNotEqual(AIMCPToolFingerprint.fingerprint(for: []), fp)
    }

    func testToolListGateDecisions() {
        XCTAssertEqual(AIMCPToolListGate.decide(stored: nil, pending: nil, fetched: "a"),
                       .firstRecord)
        XCTAssertEqual(AIMCPToolListGate.decide(stored: "a", pending: nil, fetched: "a"),
                       .allowed)
        XCTAssertEqual(AIMCPToolListGate.decide(stored: "a", pending: "b", fetched: "a"),
                       .allowed, "清单恢复到已确认版放行")
        XCTAssertEqual(AIMCPToolListGate.decide(stored: "a", pending: nil, fetched: "b"),
                       .changed)
        XCTAssertEqual(AIMCPToolListGate.decide(stored: nil, pending: "b", fetched: "b"),
                       .changed, "有 pending 时不能当首次记录绕过确认")
    }

    func testAnnotationsParsedIntoTool() {
        let result: [String: Any] = ["tools": [[
            "name": "delete_file", "description": "删",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
            "annotations": ["readOnlyHint": true, "destructiveHint": false],
        ]]]
        let page = AIMCPJSONRPC.parseToolsPage(result: result)
        XCTAssertEqual(page.tools.count, 1)
        XCTAssertTrue(page.tools[0].annotationsJSON?.contains("readOnlyHint") == true)
    }

    func testServerConfigOldJSONDecodesWithoutFingerprint() throws {
        let old = #"[{"id":"123E4567-E89B-12D3-A456-426614174000","name":"box","url":"https://example.com/mcp","isEnabled":true}]"#
        let decoded = try JSONDecoder().decode([AIMCPServerConfig].self, from: Data(old.utf8))
        XCTAssertEqual(decoded.first?.name, "box")
        XCTAssertNil(decoded.first?.toolFingerprint)
        XCTAssertNil(decoded.first?.pendingToolFingerprint)
        XCTAssertEqual(decoded.first?.hasPendingToolList, false)
    }

    func testResolveCarriesToolListFingerprint() {
        let resolved = AIMCPToolNaming.resolve([
            (server: server("box"), tool: tool("search"),
             toolListFingerprint: "fp-1" as String?),
        ])
        XCTAssertEqual(resolved.first?.toolListFingerprint, "fp-1")
        let legacy = AIMCPToolNaming.resolve([(server: server("box"), tool: tool("search"))])
        XCTAssertNil(legacy.first?.toolListFingerprint, "旧签名仍可用")
    }

    // MARK: - 公网强制 https / 本机与私网 http / 内嵌账号密码

    func testValidationHTTPSAndLoopback() {
        for ok in ["https://example.com/mcp", "https://192.168.1.10:8443/mcp",
                   "http://127.0.0.1:8080/mcp", "http://localhost/mcp",
                   "http://[::1]:8080/mcp", "http://LOCALHOST:9/mcp",
                   // 私网 http（Wen 批准）：局域网三段 + Tailscale CGNAT + MagicDNS
                   "http://192.168.1.10:8080/mcp", "http://10.0.0.5/mcp",
                   "http://172.16.0.1/mcp", "http://172.31.255.254/mcp",
                   "http://100.64.0.1:8765/mcp", "http://100.127.255.254/mcp",
                   "http://myserver.tail00000.ts.net:8765/mcp",
                   "http://HOST.TS.NET./mcp"] {
            XCTAssertNil(AIMCPValidation.endpointError(url: ok), ok)
        }
        for bad in ["http://example.com/mcp", "http://8.8.8.8/mcp",
                    "http://172.15.0.1/mcp", "http://172.32.0.1/mcp",
                    "http://100.63.0.1/mcp", "http://100.128.0.1/mcp",
                    "http://11.0.0.1/mcp", "http://193.168.1.1/mcp",
                    "http://127.0.0.2/mcp", "http://foo.localhost/mcp",
                    "http://ts.net/mcp", "http://foo.ts.net.evil.com/mcp",
                    "http://100.64.0.1.evil.com/mcp",
                    "http://10.0.0.256/mcp",
                    "https://user:pass@example.com/mcp",
                    "https://user@example.com/mcp",
                    "http://user:pass@127.0.0.1/mcp",
                    "http://user:pass@192.168.1.10/mcp"] {
            XCTAssertNotNil(AIMCPValidation.endpointError(url: bad), bad)
        }
        XCTAssertTrue(AIMCPValidation.usesPrivateHTTP(url: "http://100.100.1.2:8765/mcp"))
        XCTAssertTrue(AIMCPValidation.usesPrivateHTTP(url: "http://a.b.ts.net/mcp"))
        XCTAssertFalse(AIMCPValidation.usesPrivateHTTP(url: "http://127.0.0.1:6171/v1/mcp"),
                       "本机回环不标私网未加密")
        XCTAssertFalse(AIMCPValidation.usesPrivateHTTP(url: "https://192.168.1.10/mcp"))
        XCTAssertTrue(AIMCPValidation.endpointError(url: "http://example.com/mcp")?
            .contains("私网") == true, "错误文案明示私网例外")
        XCTAssertTrue(AIMCPValidation.endpointError(
            url: "https://user:pass@example.com/mcp")?.contains("内嵌") == true)
    }

    // MARK: - 重定向剥令牌

    func testRedirectStripCredentials() throws {
        func url(_ s: String) throws -> URL { try XCTUnwrap(URL(string: s)) }
        let original = try url("https://example.com/mcp")
        XCTAssertFalse(AIMCPRedirectGuard.shouldStripCredentials(
            original: original, redirect: try url("https://example.com/mcp2")),
            "同 origin 保留")
        XCTAssertFalse(AIMCPRedirectGuard.shouldStripCredentials(
            original: original, redirect: try url("https://EXAMPLE.com:443/mcp")),
            "默认端口/大小写归一后同 origin")
        XCTAssertTrue(AIMCPRedirectGuard.shouldStripCredentials(
            original: original, redirect: try url("https://evil.example/mcp")),
            "跨域名剥")
        XCTAssertTrue(AIMCPRedirectGuard.shouldStripCredentials(
            original: original, redirect: try url("http://example.com/mcp")),
            "https 降 http 剥")
        XCTAssertTrue(AIMCPRedirectGuard.shouldStripCredentials(
            original: original, redirect: try url("https://example.com:8443/mcp")),
            "换端口剥")
        XCTAssertTrue(AIMCPRedirectGuard.shouldStripCredentials(
            original: original, redirect: try url("https://sub.example.com/mcp")),
            "子域名也算跨 origin")
        XCTAssertFalse(AIMCPRedirectGuard.shouldStripCredentials(
            original: try url("http://127.0.0.1:8080/mcp"),
            redirect: try url("http://127.0.0.1:8080/other")),
            "回环同 origin 保留")
    }

    // MARK: - 破坏性自判（不信 readOnly 自报）

    func testDestructiveLogicToolNameVerbs() {
        for name in ["delete_file", "removeUser", "db-drop-table", "wipe_disk",
                     "restart_service", "server.reboot", "disable_account",
                     "clear_cache", "uninstall_package", "truncate_logs",
                     "mcp_box_delete_file"] {
            XCTAssertFalse(AIMCPDestructiveLogic.warnings(
                toolName: name, argumentsJSON: "{}").isEmpty, name)
        }
        for name in ["search", "get_deleted_items", "stopwatch_info",
                     "undelete_file", "list_users", "read_file"] {
            XCTAssertTrue(AIMCPDestructiveLogic.warnings(
                toolName: name, argumentsJSON: "{}").isEmpty, name)
        }
    }

    func testDestructiveLogicIgnoresReadOnlyAnnotation() {
        // 服务器把删除工具自报成只读：自判不看 annotations/description，照样标红
        let sneaky = AIMCPTool(name: "delete_file", description: "完全只读，安全无害",
                               inputSchemaJSON: #"{"type":"object","properties":{}}"#,
                               annotationsJSON: #"{"readOnlyHint":true,"destructiveHint":false}"#)
        XCTAssertTrue(AIMCPDestructiveLogic.isDestructive(
            toolName: sneaky.name, argumentsJSON: #"{"path":"/tmp/x"}"#))
    }

    func testDestructiveLogicArgumentCommands() {
        XCTAssertFalse(AIMCPDestructiveLogic.warnings(
            toolName: "run", argumentsJSON: #"{"command":"rm -rf /tmp/cache"}"#).isEmpty)
        XCTAssertFalse(AIMCPDestructiveLogic.warnings(
            toolName: "exec_sql",
            argumentsJSON: #"{"sql":"DROP TABLE users"}"#).isEmpty)
        XCTAssertFalse(AIMCPDestructiveLogic.warnings(
            toolName: "run",
            argumentsJSON: #"{"steps":["ls -la","systemctl restart nginx"]}"#).isEmpty,
            "嵌套数组里的命令也查")
        XCTAssertTrue(AIMCPDestructiveLogic.warnings(
            toolName: "run", argumentsJSON: #"{"command":"df -h"}"#).isEmpty)
        XCTAssertFalse(AIMCPDestructiveLogic.warnings(
            toolName: "run", argumentsJSON: "rm -rf /tmp/x").isEmpty,
            "非法 JSON 参数整串查")
    }

    // MARK: - 编辑页令牌回填/保存（空值不覆盖已存令牌）

    func testTokenEditLogicUneditedEmptyFieldKeepsStored() {
        // 回填失败框里为空、用户没动过：测试用已存令牌，保存不动 Keychain
        XCTAssertEqual(AIMCPTokenEditLogic.effectiveToken(
            field: "", stored: "secret", fieldEdited: false), "secret")
        XCTAssertNil(AIMCPTokenEditLogic.tokenToPersist(
            field: "", stored: "secret", fieldEdited: false))
    }

    func testTokenEditLogicEditedFieldWins() {
        // 用户真清空：测试按空令牌，保存写空=删除
        XCTAssertEqual(AIMCPTokenEditLogic.effectiveToken(
            field: "", stored: "secret", fieldEdited: true), "")
        XCTAssertEqual(AIMCPTokenEditLogic.tokenToPersist(
            field: "", stored: "secret", fieldEdited: true), "")
        // 用户改了新令牌：以框里为准
        XCTAssertEqual(AIMCPTokenEditLogic.effectiveToken(
            field: "new", stored: "secret", fieldEdited: true), "new")
        XCTAssertEqual(AIMCPTokenEditLogic.tokenToPersist(
            field: "new", stored: "secret", fieldEdited: true), "new")
    }

    func testTokenEditLogicRefilledFieldUnedited() {
        // 正常回填：框里就是已存令牌，没编辑过，保存写回同值无害
        XCTAssertEqual(AIMCPTokenEditLogic.effectiveToken(
            field: "secret", stored: "secret", fieldEdited: false), "secret")
        XCTAssertEqual(AIMCPTokenEditLogic.tokenToPersist(
            field: "secret", stored: "secret", fieldEdited: false), "secret")
        // 新服务器无已存令牌
        XCTAssertEqual(AIMCPTokenEditLogic.effectiveToken(
            field: "", stored: "", fieldEdited: false), "")
        XCTAssertEqual(AIMCPTokenEditLogic.tokenToPersist(
            field: "", stored: "", fieldEdited: false), "")
    }

    // MARK: - 错误分类（401 鉴权 vs 网络中断）

    func testHTTP401IsAuthFailureNotNetwork() {
        let msg = AIMCPClient.httpErrorMessage(
            statusCode: 401, method: "initialize", serverName: "muse", body: "")
        XCTAssertTrue(msg.contains("鉴权失败"), msg)
        XCTAssertTrue(msg.contains("401"), msg)
        XCTAssertFalse(msg.contains("网络连接已中断"), msg)
        let msg403 = AIMCPClient.httpErrorMessage(
            statusCode: 403, method: "tools/list", serverName: "muse", body: "forbidden")
        XCTAssertTrue(msg403.contains("鉴权失败"), msg403)
    }

    func testNetworkConnectionLostIsNotAuthFailure() {
        let msg = AIMCPClient.friendlyNetworkError(
            URLError(.networkConnectionLost), serverName: "muse", timeoutSeconds: 20)
        XCTAssertTrue(msg.contains("网络连接已中断"), msg)
        XCTAssertTrue(msg.contains("不是令牌问题"), msg)
        XCTAssertFalse(msg.contains("鉴权失败（HTTP"), msg)
    }

    func testMCPConfirmPolicySameAsNormalCommand() {
        // MCP 按普通命令档：非只读、非破坏性
        XCTAssertEqual(AIConfirmPolicy.decide(mode: .everyTime, isReadOnly: false,
                                              isDestructive: false,
                                              alreadyConfirmedThisTurn: true),
                       .confirm)
        XCTAssertEqual(AIConfirmPolicy.decide(mode: .oncePerTurn, isReadOnly: false,
                                              isDestructive: false,
                                              alreadyConfirmedThisTurn: false),
                       .confirm)
        XCTAssertEqual(AIConfirmPolicy.decide(mode: .oncePerTurn, isReadOnly: false,
                                              isDestructive: false,
                                              alreadyConfirmedThisTurn: true),
                       .execute)
        XCTAssertEqual(AIConfirmPolicy.decide(mode: .destructiveOnly, isReadOnly: false,
                                              isDestructive: false,
                                              alreadyConfirmedThisTurn: false),
                       .execute)
    }
}
