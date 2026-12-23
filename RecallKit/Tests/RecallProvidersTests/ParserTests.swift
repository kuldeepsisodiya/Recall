import Foundation
import Testing
@testable import RecallProviders

@Suite struct ParserTests {
    private func data(_ json: String) -> Data { Data(json.utf8) }

    @Test func claudeText() {
        let line = #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"hi"}},"parent_tool_use_id":null}"#
        #expect(ClaudeEventParser.parse(data(line)) == .text("hi"))
    }

    @Test func claudeIgnoresThinkingAndNoise() {
        let thinking = #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hm"}}}"#
        #expect(ClaudeEventParser.parse(data(thinking)) == nil)
        #expect(ClaudeEventParser.parse(data("not json")) == nil)
        #expect(ClaudeEventParser.parse(data(#"{"type":"system","subtype":"init"}"#)) == nil)
    }

    @Test func claudeErrorsAreReportedUnlessInterrupted() {
        let line = data(#"{"type":"result","subtype":"error_during_execution","is_error":true,"result":"Not logged in"}"#)
        #expect(ClaudeEventParser.parse(line) == .turnFailed("Not logged in"))
        #expect(ClaudeEventParser.parse(line, interrupted: true) == .turnEnded)
    }

    @Test func codexEvents() {
        #expect(CodexEventParser.parse(data(#"{"method":"item/agentMessage/delta","params":{"delta":"a"}}"#)) == .text("a"))
        #expect(CodexEventParser.parse(data(#"{"method":"turn/started","params":{"turn":{"id":"t1"}}}"#)) == .turnStarted(id: "t1"))
        #expect(CodexEventParser.parse(data(#"{"method":"turn/completed","params":{"turn":{"status":"failed","error":{"message":"limit"}}}}"#)) == .turnFailed("limit"))
        #expect(CodexEventParser.parse(data(#"{"id":2,"result":{"thread":{"id":"th"}}}"#)) == .response(id: 2, threadID: "th", error: nil))
    }

    @Test func codexApprovalIsRecognised() {
        let line = #"{"id":7,"method":"item/commandExecution/requestApproval","params":{}}"#
        #expect(CodexEventParser.parse(data(line)) == .permissionRequest(id: "7", isNumeric: true))
    }

    @Test func agentsStartWithoutTools() {
        let claude = ClaudeCodeProvider.arguments(instructions: "x", model: nil)
        #expect(claude.firstIndex(of: "--tools").map { claude[$0 + 1] } == "")
        #expect(claude.contains("--strict-mcp-config"))
        let codex = CodexProvider.arguments(disabling: ["a"])
        #expect(codex.contains("shell_tool") && codex.contains("mcp_servers.a.enabled=false"))
        #expect(CodexProvider.serverNames(from: "oops") == nil)
    }

    @Test func environmentIsMinimal() {
        let allowed: Set = ["PATH", "HOME", "NO_COLOR", "USER", "LOGNAME", "TMPDIR", "LANG"]
        #expect(Set(AgentLocator.minimalEnvironment().keys).isSubset(of: allowed))
    }
}
