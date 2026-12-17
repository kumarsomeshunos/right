import Foundation

/// Minimal client for the owner's personal knowledge-graph MCP server (Streamable HTTP).
///
/// Only what Right needs: open a session and call `search`. The session is opened once and
/// reused, because the handshake alone costs about as much as a search.
actor MemoryClient {

    /// The one non-OpenAI host this app talks to. See decision 38 in ARCHITECTURE.md.
    static let endpoint = URL(string: "https://allofme.kumarsomesh.com/mcp")!

    enum Failure: LocalizedError {
        case http(Int)
        case rpc(String)
        case malformed

        var errorDescription: String? {
            switch self {
            case .http(let code): return "Notes server returned \(code)."
            case .rpc(let message): return "Notes server: \(message)"
            case .malformed: return "Could not read the notes server's reply."
            }
        }
    }

    private let authorization: String
    private var sessionID: String?
    private var nextID = 1

    /// Accepts the token with or without the `Bearer ` prefix.
    init(token: String) {
        self.authorization = Self.authorizationValue(for: token)
    }

    nonisolated static func authorizationValue(for token: String) -> String {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.lowercased().hasPrefix("bearer ") ? trimmed : "Bearer \(trimmed)"
    }

    /// Opens the session ahead of the first question, so that question does not pay for it.
    func warmUp() async throws {
        try await ensureSession()
    }

    /// Runs the server's `search` tool and returns its text.
    func search(_ query: String) async throws -> String {
        try await ensureSession()
        do {
            return try await callSearch(query)
        } catch Failure.http(404) {
            // The server forgot the session (restart or expiry). Open a new one, once.
            sessionID = nil
            try await ensureSession()
            return try await callSearch(query)
        }
    }

    // MARK: - Protocol

    private func ensureSession() async throws {
        guard sessionID == nil else { return }

        let params: [String: Any] = [
            "protocolVersion": "2025-03-26",
            "capabilities": [String: Any](),
            "clientInfo": ["name": "Right", "version": "1"]
        ]
        let (_, headers) = try await rpc(method: "initialize", params: params, expectsReply: true)
        sessionID = headers["Mcp-Session-Id"]
        _ = try await rpc(method: "notifications/initialized", params: nil, expectsReply: false)
    }

    private func callSearch(_ query: String) async throws -> String {
        let params: [String: Any] = ["name": "search", "arguments": ["query": query]]
        let (result, _) = try await rpc(method: "tools/call", params: params, expectsReply: true)
        return Self.condensed(try Self.text(fromToolResult: result))
    }

    private func rpc(
        method: String, params: [String: Any]?, expectsReply: Bool
    ) async throws -> ([String: Any], [String: String]) {
        var body: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let params { body["params"] = params }
        if expectsReply {
            body["id"] = nextID
            nextID += 1
        }

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        // Without a User-Agent of our own the server's CDN may refuse a generic client.
        request.setValue("Right/1", forHTTPHeaderField: "User-Agent")
        if let sessionID { request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.malformed }
        guard (200..<300).contains(http.statusCode) else { throw Failure.http(http.statusCode) }

        var headers: [String: String] = [:]
        if let id = http.value(forHTTPHeaderField: "Mcp-Session-Id") { headers["Mcp-Session-Id"] = id }

        guard expectsReply else { return ([:], headers) }
        return (try Self.result(fromReply: data), headers)
    }

    // MARK: - Parsing (static, so it tests without a network)

    /// A reply is either plain JSON or an SSE stream whose `data:` line carries the JSON.
    nonisolated static func result(fromReply data: Data) throws -> [String: Any] {
        let text = String(data: data, encoding: .utf8) ?? ""
        let json: String
        // `components(separatedBy: .newlines)`, not `split(separator: "\n")`: SSE uses CRLF, and
        // Swift treats "\r\n" as one Character that is not equal to "\n".
        if let line = text.components(separatedBy: .newlines).first(where: { $0.hasPrefix("data:") }) {
            json = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        } else {
            json = text
        }

        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        else { throw Failure.malformed }

        if let error = root["error"] as? [String: Any] {
            throw Failure.rpc(error["message"] as? String ?? "unknown error")
        }
        guard let result = root["result"] as? [String: Any] else { throw Failure.malformed }
        return result
    }

    /// The server's search reply leads with long hub summaries (about 15 KB of the 20 KB), which
    /// would crowd the few concrete nodes and facts out of the model's input. Keep those, and
    /// reduce hubs to their names. Anything unrecognised is passed through whole.
    nonisolated static func condensed(_ text: String) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        else { return text }

        var lines: [String] = []
        let hubs = (root["hubs"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        if !hubs.isEmpty { lines.append("Related areas: " + hubs.joined(separator: ", ")) }

        for node in root["nodes"] as? [[String: Any]] ?? [] {
            guard let name = node["name"] as? String else { continue }
            let summary = node["summary"] as? String ?? ""
            lines.append("- \(name): \(summary)")
        }
        for fact in root["facts"] as? [[String: Any]] ?? [] {
            if let sentence = fact["fact"] as? String { lines.append("- \(sentence)") }
        }
        return lines.isEmpty ? text : lines.joined(separator: "\n")
    }

    nonisolated static func text(fromToolResult result: [String: Any]) throws -> String {
        let pieces = (result["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
        let text = pieces.joined(separator: "\n")
        if result["isError"] as? Bool == true { throw Failure.rpc(String(text.prefix(200))) }
        return text
    }
}
