import Foundation
import XCTest

@testable import NetKittyLogic

/// Answers every request itself. A session built on it has no other protocol, so nothing in
/// these tests can reach a real API.
final class AIStubURLProtocol: URLProtocol {
    struct Seen: Sendable {
        let url: URL?
        let method: String?
        let headers: [String: String]
        let body: Data?
    }

    nonisolated(unsafe) static var reply: (status: Int, body: String) = (200, "")
    nonisolated(unsafe) static var fails: URLError?
    nonisolated(unsafe) static var seen: [Seen] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            stream.close()
            body = data
        }
        Self.seen.append(Seen(url: request.url, method: request.httpMethod, headers: request.allHTTPHeaderFields ?? [:], body: body))
        if let fails = Self.fails {
            client?.urlProtocol(self, didFailWithError: fails)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.reply.status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static var transport: URLSessionTransport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AIStubURLProtocol.self]
        return URLSessionTransport(session: URLSession(configuration: configuration))
    }

    static func reset(status: Int = 200, body: String = "") {
        reply = (status, body)
        fails = nil
        seen = []
    }
}

private func completion(_ content: String) -> String {
    let escaped = String(data: try! JSONEncoder().encode(content), encoding: .utf8)!
    return #"{"id":"x","choices":[{"index":0,"message":{"role":"assistant","content":"# + escaped + #"}}]}"#
}

final class AIClientTests: XCTestCase {
    private let key = "sk-test-0123456789"

    override func setUp() { AIStubURLProtocol.reset() }

    private func client(endpoint: String = "https://llm.example/v1", model: String = "m-1") -> AIClient {
        AIClient(endpoint: endpoint, model: model, apiKey: key, transport: AIStubURLProtocol.transport)
    }

    func testSendsAChatCompletionAndReadsTheReply() async throws {
        AIStubURLProtocol.reset(body: completion("  df -h\n"))
        let reply = try await client().complete([.system("s"), .user("disk space")], maxTokens: 50)
        XCTAssertEqual(reply, "df -h")
        let seen = try XCTUnwrap(AIStubURLProtocol.seen.first)
        XCTAssertEqual(seen.url?.absoluteString, "https://llm.example/v1/chat/completions")
        XCTAssertEqual(seen.method, "POST")
        XCTAssertEqual(seen.headers["Authorization"], "Bearer \(key)")
        XCTAssertEqual(seen.headers["Content-Type"], "application/json")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(seen.body)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "m-1")
        XCTAssertEqual(body["max_tokens"] as? Int, 50)
        XCTAssertEqual(body["stream"] as? Bool, false)
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages, [["role": "system", "content": "s"], ["role": "user", "content": "disk space"]])
    }

    func testErrorsSayWhatWentWrongAndNeverShowTheKey() async {
        AIStubURLProtocol.reset(status: 400, body: #"{"error":{"message":"bad key sk-test-0123456789\u001b[31m"}}"#)
        do {
            _ = try await client().complete([.user("x")])
            XCTFail("expected an error")
        } catch let error as AIError {
            XCTAssertEqual(error, .http(status: 400, message: "bad key …[31m"))
            XCTAssertFalse(error.message.contains(key))
        } catch {
            XCTFail("\(error)")
        }

        AIStubURLProtocol.reset(status: 401, body: "{}")
        await assertThrows(.http(status: 401, message: nil))
        XCTAssertEqual(AIError.http(status: 401, message: nil).message, "The endpoint did not accept the API key.")

        AIStubURLProtocol.reset(status: 200, body: "<html>")
        await assertThrows(.badReply)

        AIStubURLProtocol.reset(status: 200, body: completion("   "))
        await assertThrows(.empty)
    }

    func testNetworkFailure() async {
        AIStubURLProtocol.reset()
        AIStubURLProtocol.fails = URLError(.notConnectedToInternet)
        do {
            _ = try await client().complete([.user("x")])
            XCTFail("expected an error")
        } catch let error as AIError {
            guard case .network = error else { return XCTFail("\(error)") }
        } catch {
            XCTFail("\(error)")
        }
    }

    func testNothingIsSentWithoutAKeyOrModel() async {
        let noKey = AIClient(endpoint: "https://x.example", model: "m", apiKey: "", transport: AIStubURLProtocol.transport)
        do { _ = try await noKey.complete([.user("x")]) } catch { XCTAssertEqual(error as? AIError, .noKey) }
        do { _ = try await client(model: " ").complete([.user("x")]) } catch { XCTAssertEqual(error as? AIError, .noModel) }
        XCTAssertTrue(AIStubURLProtocol.seen.isEmpty)
    }

    private func assertThrows(_ expected: AIError, line: UInt = #line) async {
        do {
            _ = try await client().complete([.user("x")])
            XCTFail("expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? AIError, expected, line: line)
        }
    }

    func testEndpoints() throws {
        XCTAssertEqual(try AIEndpoint.chatURL("https://api.openai.com/v1").absoluteString, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(try AIEndpoint.chatURL(" https://x.example/v1/ ").absoluteString, "https://x.example/v1/chat/completions")
        XCTAssertEqual(
            try AIEndpoint.chatURL("https://x.example/openai/chat/completions").absoluteString,
            "https://x.example/openai/chat/completions")
        XCTAssertEqual(try AIEndpoint.chatURL("http://localhost:11434/v1").absoluteString, "http://localhost:11434/v1/chat/completions")
        XCTAssertEqual(try AIEndpoint.chatURL("http://127.0.0.1:1234/v1").host, "127.0.0.1")
        for bad in ["http://llm.example/v1", "ftp://x.example", "api.openai.com/v1", "", "https://user:pw@x.example/v1",
                    "https://x.example/v1?key=1"] {
            XCTAssertThrowsError(try AIEndpoint.chatURL(bad), bad)
        }
    }
}

final class AIPromptsTests: XCTestCase {
    func testCommandPromptHasTheSystemAndOutputOnlyWhenGiven() {
        let plain = AIPrompts.command(request: " free disk space ", os: "ubuntu", lastOutput: nil)
        XCTAssertEqual(plain.count, 2)
        XCTAssertTrue(plain[0].content.contains("Linux (ubuntu)"))
        XCTAssertEqual(plain[1].content, "free disk space")
        let withOutput = AIPrompts.command(request: "why", os: nil, lastOutput: "E: Unable to locate package")
        XCTAssertTrue(withOutput[1].content.contains("E: Unable to locate package"))
        XCTAssertTrue(withOutput[0].content.contains("Linux or another Unix-like system"))
        XCTAssertTrue(AIPrompts.snippet(description: "backup", os: "macos")[0].content.contains("macOS"))
    }

    func testCleaningCommands() {
        XCTAssertEqual(AIPrompts.cleanCommand("```bash\nls -la\n```"), "ls -la")
        XCTAssertEqual(AIPrompts.cleanCommand("Here:\n```\ndf -h\n```\nDone"), "df -h")
        XCTAssertEqual(AIPrompts.cleanCommand("`uptime`"), "uptime")
        XCTAssertEqual(AIPrompts.cleanCommand("$ sudo apt update"), "sudo apt update")
        XCTAssertEqual(AIPrompts.cleanCommand("echo hi\u{1B}[31m"), "echo hi[31m")
        XCTAssertEqual(AIPrompts.cleanCommand("for f in *; do\n  echo $f\ndone"), "for f in *; do\n  echo $f\ndone")
    }

    func testAISuggestionsOnlyGoOnFromWhatWasTyped() {
        XCTAssertEqual(
            AIPrompts.suggestion(for: "docker ps", completion: "docker ps -a --format '{{.Names}}'"),
            Autocomplete.Suggestion(text: "docker ps -a --format '{{.Names}}'", insertion: " -a --format '{{.Names}}'", source: .ai))
        XCTAssertNil(AIPrompts.suggestion(for: "docker ps", completion: "docker ps"))
        XCTAssertNil(AIPrompts.suggestion(for: "docker ps", completion: "podman ps -a"), "it would have to delete")
        XCTAssertNil(AIPrompts.suggestion(for: "ls", completion: "ls -la\nrm -rf /"))
    }

    func testLastOutputIsBounded() {
        let lines = (1...100).map { "line \($0)   " } + ["", ""]
        let text = AIPrompts.lastOutput(lines, maxLines: 3)
        XCTAssertEqual(text, "line 98\nline 99\nline 100")
        XCTAssertEqual(AIPrompts.lastOutput([String(repeating: "x", count: 9000)]).count, 4000)
    }
}

@MainActor
final class AIAssistantTests: XCTestCase {
    override func setUp() { AIStubURLProtocol.reset() }

    func testTheKeyLivesInTheSecretStoreOnly() async throws {
        let defaults = MemoryPreferences()
        let secrets = MemorySecretStore()
        let ai = AIAssistant(defaults: defaults, secrets: secrets)
        XCTAssertEqual(ai.endpoint, "https://api.openai.com/v1")
        XCTAssertFalse(ai.hasKey)
        XCTAssertFalse(ai.isConfigured)
        try await ai.saveKey("  sk-abc  ")
        XCTAssertEqual(try secrets.get(key: AIAssistant.keyName), Data("sk-abc".utf8))
        XCTAssertTrue(ai.hasKey)
        XCTAssertTrue(ai.isConfigured)
        XCTAssertTrue(AIAssistant(defaults: defaults, secrets: secrets).hasKey)
        // Only the fact that a key is saved goes into preferences.
        for key in [DefaultsKey.aiEndpoint, DefaultsKey.aiModel, DefaultsKey.aiKeySaved] {
            XCTAssertNotEqual(defaults.string(forKey: key), "sk-abc")
        }
        try await ai.removeKey()
        XCTAssertNil(try secrets.get(key: AIAssistant.keyName))
        XCTAssertFalse(ai.hasKey)
    }

    func testAskingForACommand() async throws {
        let ai = AIAssistant(defaults: MemoryPreferences(), secrets: MemorySecretStore())
        ai.transport = AIStubURLProtocol.transport
        ai.endpoint = "https://llm.example/v1"
        do {
            _ = try await ai.command(for: "x", os: nil, lastOutput: nil)
            XCTFail("no key yet")
        } catch {
            XCTAssertEqual(error as? AIError, .noKey)
        }
        try await ai.saveKey("sk-abc")
        AIStubURLProtocol.reset(body: completion("```sh\nsudo systemctl restart nginx\n```"))
        let command = try await ai.command(for: "restart nginx", os: "debian", lastOutput: nil)
        XCTAssertEqual(command, "sudo systemctl restart nginx")
        XCTAssertEqual(AIStubURLProtocol.seen.count, 1)

        AIStubURLProtocol.reset(body: completion("tar -czf backup.tgz /srv"))
        let script = try await ai.snippet(for: "back up /srv")
        XCTAssertEqual(script, "tar -czf backup.tgz /srv")

        AIStubURLProtocol.reset(status: 500, body: "{}")
        let none = await ai.completion(for: "git ch", os: nil)
        XCTAssertNil(none)
    }
}
