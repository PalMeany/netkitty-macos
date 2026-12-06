import Foundation
import Observation

// AI, bring your own key: any endpoint that speaks OpenAI's `/chat/completions`, with the
// user's own key, kept in the Keychain. NetKitty has no AI server of its own.
//
// Nothing is sent until the user asks: a request names the host's system and holds what the
// user typed into the AI box, and the terminal's last output only when they tick the box for
// it. The key goes in the Authorization header and nowhere else: not in errors, not in logs.

struct ChatMessage: Codable, Equatable, Sendable {
    let role: String
    let content: String

    static func system(_ text: String) -> ChatMessage { ChatMessage(role: "system", content: text) }
    static func user(_ text: String) -> ChatMessage { ChatMessage(role: "user", content: text) }
}

enum AIError: Error, Equatable {
    case noKey
    case noModel
    case badEndpoint
    case http(status: Int, message: String?)
    case badReply
    case empty
    case network(String)

    var message: String {
        switch self {
        case .noKey: "Add an API key in Settings → AI."
        case .noModel: "Add a model name in Settings → AI."
        case .badEndpoint: "The endpoint must be an https:// address, or http:// on this Mac."
        case .http(401, _), .http(403, _): "The endpoint did not accept the API key."
        case .http(404, let detail): "The endpoint or model was not found." + (detail.map { " \($0)" } ?? "")
        case .http(429, _): "The endpoint says too many requests. Try again in a moment."
        case .http(let status, let detail): "The endpoint answered \(status)." + (detail.map { " \($0)" } ?? "")
        case .badReply: "The endpoint’s reply was not a chat completion."
        case .empty: "The model sent back nothing."
        case .network(let detail): "Could not reach the endpoint: \(detail)"
        }
    }
}

/// Sends one request. URLSession in the app; tests give it a session whose only protocol is
/// a stub, so no test ever reaches a real API.
protocol AITransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, URLResponse)
}

struct URLSessionTransport: AITransport {
    let session: URLSession

    static let shared = URLSessionTransport(session: URLSession(configuration: .ephemeral))

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }
}

enum AIEndpoint {
    static let defaultURL = "https://api.openai.com/v1"

    /// `<endpoint>/chat/completions`. HTTPS only, except to this Mac, where a local model
    /// server such as Ollama or LM Studio listens on plain HTTP.
    static func chatURL(_ endpoint: String) throws -> URL {
        var text = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard let base = URL(string: text), let scheme = base.scheme?.lowercased(), let host = base.host?.lowercased(),
            !host.isEmpty, base.user == nil, base.password == nil, base.query == nil, base.fragment == nil
        else { throw AIError.badEndpoint }
        let local = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        guard scheme == "https" || (scheme == "http" && local) else { throw AIError.badEndpoint }
        if base.path.hasSuffix("/chat/completions") { return base }
        return base.appendingPathComponent("chat").appendingPathComponent("completions")
    }
}

/// One call to `/chat/completions`, without streaming.
struct AIClient: Sendable {
    let endpoint: String
    let model: String
    let apiKey: String
    var transport: AITransport = URLSessionTransport.shared
    var timeout: TimeInterval = 45

    func complete(_ messages: [ChatMessage], maxTokens: Int = 400) async throws -> String {
        let model = model.trimmingCharacters(in: .whitespaces)
        guard !model.isEmpty else { throw AIError.noModel }
        guard !apiKey.isEmpty else { throw AIError.noKey }
        var request = URLRequest(url: try AIEndpoint.chatURL(endpoint), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpShouldHandleCookies = false
        struct Body: Encodable {
            let model: String
            let messages: [ChatMessage]
            let temperature: Double
            let max_tokens: Int
            let stream: Bool
        }
        request.httpBody = try JSONEncoder().encode(
            Body(model: model, messages: messages, temperature: 0.2, max_tokens: maxTokens, stream: false))

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AIError.network(redact((error as? URLError)?.localizedDescription ?? "\(error)"))
        }
        guard let http = response as? HTTPURLResponse else { throw AIError.badReply }
        guard (200..<300).contains(http.statusCode) else {
            throw AIError.http(status: http.statusCode, message: Self.errorDetail(data).map(redact))
        }
        struct Reply: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message?
                let text: String?
            }
            let choices: [Choice]
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw AIError.badReply }
        let content = reply.choices.first.flatMap { $0.message?.content ?? $0.text } ?? ""
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AIError.empty }
        return trimmed
    }

    /// The `error.message` an OpenAI-style server sends, short and on one line.
    static func errorDetail(_ data: Data) -> String? {
        struct Failure: Decodable {
            struct Detail: Decodable { let message: String? }
            let error: Detail?
        }
        guard let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error?.message else { return nil }
        let line = UntrustedText.singleLine(message, limit: 200)
        return line.isEmpty ? nil : line
    }

    /// A server may echo the key back in an error. It never reaches the screen.
    private func redact(_ text: String) -> String {
        guard apiKey.count >= 4 else { return text }
        return text.replacingOccurrences(of: apiKey, with: "…")
    }
}

/// What NetKitty asks the model, and how it reads the answers.
enum AIPrompts {
    /// The system the command is for, in words.
    static func systemName(_ os: String?) -> String {
        switch os {
        case nil, "generic"?: "Linux or another Unix-like system"
        case "macos"?: "macOS"
        case "windows"?: "Windows (OpenSSH, so the shell may be PowerShell or cmd)"
        case "freebsd"?: "FreeBSD"
        case let name?: "Linux (\(name))"
        }
    }

    static func command(request: String, os: String?, lastOutput: String?) -> [ChatMessage] {
        var user = request.trimmingCharacters(in: .whitespacesAndNewlines)
        if let lastOutput, !lastOutput.isEmpty {
            user += "\n\nThe last lines in the terminal:\n```\n\(lastOutput)\n```"
        }
        return [
            .system(
                "You turn a request into a shell command for \(systemName(os)). Reply with the command only: "
                    + "no explanation, no Markdown, no code fences. Use one line when you can. Do not add "
                    + "destructive options the request did not ask for."),
            .user(user),
        ]
    }

    static func snippet(description: String, os: String?) -> [ChatMessage] {
        [
            .system(
                "You write a short shell script for a saved snippet, for \(systemName(os)). Reply with the script "
                    + "only: no explanation, no Markdown, no code fences. Keep it short and portable."),
            .user(description.trimmingCharacters(in: .whitespacesAndNewlines)),
        ]
    }

    /// Finish the line being typed. The reply is the whole line.
    static func completion(line: String, os: String?) -> [ChatMessage] {
        [
            .system(
                "You complete a shell command being typed on \(systemName(os)). Reply with the whole command "
                    + "line on one line, starting with exactly the text given, and nothing else. If there is no "
                    + "useful completion, reply with the text given unchanged."),
            .user(line),
        ]
    }

    static let test: [ChatMessage] = [.system("Reply with the word OK."), .user("OK?")]

    /// The command out of a reply: code fences, a `$ ` prompt and stray quotes go.
    static func cleanCommand(_ reply: String) -> String {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if let open = text.range(of: "```") {
            var inner = text[open.upperBound...]
            if let close = inner.range(of: "```") { inner = inner[..<close.lowerBound] }
            // The language tag on the opening line.
            if let newline = inner.firstIndex(of: "\n"),
                !inner[..<newline].contains(" "), inner[..<newline].count < 16
            {
                inner = inner[inner.index(after: newline)...]
            }
            text = String(inner).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if text.hasPrefix("`"), text.hasSuffix("`"), text.count > 2, !text.dropFirst().dropLast().contains("`") {
            text = String(text.dropFirst().dropLast())
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            line.hasPrefix("$ ") ? String(line.dropFirst(2)) : String(line)
        }
        return UntrustedText.cleaned(lines.joined(separator: "\n"), limit: 4000)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A model's completion of `input` as a suggestion, if it really goes on from what was
    /// typed: one line, no control characters, and longer.
    static func suggestion(for input: String, completion: String) -> Autocomplete.Suggestion? {
        let line = cleanCommand(completion)
        guard !line.contains("\n"), line.count > input.count, line.hasPrefix(input),
            ShellHistory.clean(line) != nil
        else { return nil }
        return Autocomplete.Suggestion(text: line, insertion: String(line.dropFirst(input.count)), source: .ai)
    }

    /// The end of the terminal's text, for "Include last output": at most this many lines
    /// and characters, with blank lines at the end left off.
    static func lastOutput(_ lines: [String], maxLines: Int = 40, maxCharacters: Int = 4000) -> String {
        var trimmed = lines.map { $0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
        while let last = trimmed.last, last.isEmpty { trimmed.removeLast() }
        var text = trimmed.suffix(maxLines).joined(separator: "\n")
        if text.count > maxCharacters { text = String(text.suffix(maxCharacters)) }
        return UntrustedText.cleaned(text, limit: maxCharacters)
    }
}

extension DefaultsKey {
    static let aiEndpoint = "aiEndpoint"
    static let aiModel = "aiModel"
    static let aiKeySaved = "aiKeySaved"
}

/// Settings → AI, and the calls the app makes with it.
@MainActor
@Observable
final class AIAssistant {
    nonisolated static let keyName = "netkitty.ai.api_key"
    static let defaultModel = "gpt-4o-mini"

    var endpoint: String { didSet { defaults.set(endpoint, forKey: DefaultsKey.aiEndpoint) } }
    var model: String { didSet { defaults.set(model, forKey: DefaultsKey.aiModel) } }
    /// A key was saved. Kept as a preference, so that showing Settings never reads the Keychain.
    private(set) var hasKey: Bool { didSet { defaults.set(hasKey, forKey: DefaultsKey.aiKeySaved) } }

    @ObservationIgnored private let defaults: PreferenceStore
    @ObservationIgnored private let secrets: SecretStore
    @ObservationIgnored var transport: AITransport = URLSessionTransport.shared

    init(defaults: PreferenceStore, secrets: SecretStore) {
        self.defaults = defaults
        self.secrets = secrets
        endpoint = defaults.string(forKey: DefaultsKey.aiEndpoint) ?? AIEndpoint.defaultURL
        model = defaults.string(forKey: DefaultsKey.aiModel) ?? Self.defaultModel
        hasKey = defaults.bool(forKey: DefaultsKey.aiKeySaved)
    }

    /// Ready to be asked: a key, a model and an endpoint.
    var isConfigured: Bool {
        hasKey && !model.trimmingCharacters(in: .whitespaces).isEmpty && (try? AIEndpoint.chatURL(endpoint)) != nil
    }

    func saveKey(_ key: String) async throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let secrets = self.secrets
        try await Task.detached { try secrets.set(key: Self.keyName, value: Data(trimmed.utf8)) }.value
        hasKey = true
    }

    func removeKey() async throws {
        let secrets = self.secrets
        try await Task.detached { try secrets.delete(key: Self.keyName) }.value
        hasKey = false
    }

    /// Reads the key off the main thread, for one request.
    private func client() async throws -> AIClient {
        let secrets = self.secrets
        let data = try await Task.detached { try secrets.get(key: Self.keyName) }.value
        guard let data, let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            hasKey = false
            throw AIError.noKey
        }
        return AIClient(endpoint: endpoint, model: model, apiKey: key, transport: transport)
    }

    /// Settings → AI → Test: one tiny request.
    func test() async throws {
        _ = try await client().complete(AIPrompts.test, maxTokens: 5)
    }

    /// Ask AI: a shell command for a request in plain words. Shown, never run by itself.
    func command(for request: String, os: String?, lastOutput: String?) async throws -> String {
        let reply = try await client().complete(AIPrompts.command(request: request, os: os, lastOutput: lastOutput))
        let command = AIPrompts.cleanCommand(reply)
        guard !command.isEmpty else { throw AIError.empty }
        return command
    }

    /// Generate snippet: a script from a description.
    func snippet(for description: String, os: String? = nil) async throws -> String {
        let reply = try await client().complete(AIPrompts.snippet(description: description, os: os), maxTokens: 800)
        let script = AIPrompts.cleanCommand(reply)
        guard !script.isEmpty else { throw AIError.empty }
        return script
    }

    /// Autocomplete: the whole line, or nil when the model has nothing or fails.
    func completion(for line: String, os: String?) async -> String? {
        try? await client().complete(AIPrompts.completion(line: line, os: os), maxTokens: 80)
    }
}
