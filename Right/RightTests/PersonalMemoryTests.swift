import Foundation
import Testing
@testable import Right

struct PersonalMemoryTests {

    @Test func parsesSSEReply() throws {
        let body = "event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":3,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"hello\"}]}}\n\n"
        let result = try MemoryClient.result(fromReply: Data(body.utf8))
        #expect(try MemoryClient.text(fromToolResult: result) == "hello")
    }

    @Test func parsesCRLFSSEReply() throws {
        let body = "event: message\r\ndata: {\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"content\":[{\"text\":\"x\"}]}}\r\n\r\n"
        let result = try MemoryClient.result(fromReply: Data(body.utf8))
        #expect(try MemoryClient.text(fromToolResult: result) == "x")
    }

    @Test func parsesPlainJSONReply() throws {
        let body = "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"content\":[{\"text\":\"a\"},{\"text\":\"b\"}]}}"
        let result = try MemoryClient.result(fromReply: Data(body.utf8))
        #expect(try MemoryClient.text(fromToolResult: result) == "a\nb")
    }

    @Test func rpcErrorThrows() {
        let body = "data: {\"jsonrpc\":\"2.0\",\"id\":1,\"error\":{\"code\":-32000,\"message\":\"nope\"}}"
        #expect(throws: MemoryClient.Failure.self) {
            try MemoryClient.result(fromReply: Data(body.utf8))
        }
    }

    @Test func toolErrorThrows() {
        let result: [String: Any] = ["isError": true, "content": [["text": "bad"]]]
        #expect(throws: MemoryClient.Failure.self) { try MemoryClient.text(fromToolResult: result) }
    }

    @Test func condensingKeepsNodesAndFactsAndDropsHubSummaries() {
        let raw = "{\"hubs\":[{\"name\":\"Tools\",\"summary\":\"LONG\"}],\"nodes\":[{\"name\":\"Swift\",\"summary\":\"Main language\"}],\"facts\":[{\"fact\":\"Prefers SwiftUI.\"}]}"
        let out = MemoryClient.condensed(raw)
        #expect(out.contains("Tools"))
        #expect(!out.contains("LONG"))
        #expect(out.contains("- Swift: Main language"))
        #expect(out.contains("- Prefers SwiftUI."))
    }

    @Test func condensingPassesUnknownShapesThrough() {
        #expect(MemoryClient.condensed("plain text") == "plain text")
        #expect(MemoryClient.condensed("{\"other\":1}") == "{\"other\":1}")
    }

    @Test func bearerPrefixIsAddedOnlyOnce() {
        #expect(MemoryClient.authorizationValue(for: " abc ") == "Bearer abc")
        #expect(MemoryClient.authorizationValue(for: "Bearer abc") == "Bearer abc")
    }

    @Test func queriesAreCappedAtTwo() {
        #expect(PersonalAnswer.parseQueries("one\n\n two \nthree") == ["one", "two"])
    }

    @Test func noneMeansNothingToSearch() {
        #expect(PersonalAnswer.parseQueries("NONE").isEmpty)
        #expect(PersonalAnswer.parseQueries(" none. ").isEmpty)
        #expect(PersonalAnswer.isNone("None"))
        #expect(!PersonalAnswer.isNone("Nonetheless, yes"))
    }

    @Test func oneShotGateAdmitsOnlyTheFirstCaller() {
        let gate = OneShotGate()
        #expect(gate.claim())
        #expect(!gate.claim())
        #expect(!gate.claim())
    }
}
