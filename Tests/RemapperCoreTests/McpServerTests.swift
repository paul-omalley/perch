import Foundation
import Testing
@testable import RemapperCore

@Suite struct McpServerTests {
    final class Calls { var all: [(method: String, path: String, body: JSONValue?)] = [] }

    private func server(_ calls: Calls, deny: [String] = [], readOnly: Bool = false) -> McpServer {
        McpServer(version: "9.9.9", deny: deny, readOnly: readOnly) { method, path, body in
            calls.all.append((method, path, body))
            return McpReply(ok: true, body: .object(["message": .string("Muted"), "state": .object([:])]))
        }
    }

    private func call(_ s: McpServer, _ tool: String, _ args: String = "{}") -> JSONValue? {
        s.handle(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(args)}}"#)
    }

    @Test func offersEveryCommandAndRunsOne() {
        let calls = Calls(), s = server(calls)
        for c in Automation.commands { #expect(s.tools.contains { $0.name == McpServer.toolName(c.id) }) }
        #expect(Set(s.tools.map(\.name)).count == s.tools.count)
        let reply = call(s, "audio_mute", #"{"scope":"output"}"#)
        #expect(reply?.asObject?["result"]?.asObject?["isError"]?.asBool == false)
        #expect(calls.all.first?.path == "/v2/command")
        #expect(s.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
    }

    @Test func readingTheMonitorsGivesTheirReadings() {
        let s = McpServer(version: "9.9.9") { _, _, _ in
            McpReply(ok: true, body: .object(["message": .string("1 monitor"), "state": .object(["paused": .bool(false), "deskKvm": .object(["monitors": .array([])])])]))
        }
        let content = call(s, "desk-kvm_read")?.asObject?["result"]?.asObject?["content"]
        guard case .array(let items)? = content, let text = items.first?.asObject?["text"]?.asString else { Issue.record("no text"); return }
        let data = JSONValue.parse(text)?.asObject
        #expect(data?["deskKvm"] != nil && data?["state"] == nil)
    }

    @Test func deniedToolsCannotBeCalled() {
        let calls = Calls(), s = server(calls, deny: ["audio.*"])
        #expect(!s.tools.contains { $0.name == "audio_mute" })
        #expect(call(s, "audio_mute")?.asObject?["error"] != nil)
        #expect(server(calls, readOnly: true).tools.allSatisfy(\.readOnly))
        #expect(calls.all.isEmpty)
    }

    @Test func onlyTheConfirmArgumentConfirms() {
        let calls = Calls(), s = server(calls)
        _ = call(s, "perch_api_delete", #"{"path":"/v2/workspaces/a?confirm=true"}"#)
        _ = call(s, "perch_api_delete", #"{"path":"/v2/workspaces/a","confirm":true}"#)
        #expect(calls.all.map(\.path) == ["/v2/workspaces/a", "/v2/workspaces/a?confirm=true"])
        for path in ["/v1/command", "/v2/command", "/v2/%63ommand/", "/v2/../v1/command", "/v2/events"] {
            #expect(McpServer.refusal(method: "POST", path: path) != nil)
        }
    }
}
