import Foundation
import Security

public enum ClaudeError: LocalizedError, Equatable {
    case noKey, badKey, busy, refused, cut, unreadable, http(Int, String)

    public var errorDescription: String? {
        switch self {
        case .noKey: "Claude API 키가 없어요. 설정(⌘,)에서 먼저 넣어 주세요."
        case .badKey: "Claude API 키가 맞지 않아요. 설정(⌘,)에서 다시 넣어 주세요."
        case .busy: "Claude API가 붐비거나 사용 한도에 걸렸어요. 잠시 뒤에 다시 해 주세요."
        case .refused: "Claude가 이 주제로 쓰는 것을 거절했어요. 주제를 바꿔 주세요."
        case .cut: "답이 중간에 끊겼어요. 다시 해 주세요."
        case .unreadable: "Claude의 답을 읽지 못했어요. 다시 해 주세요."
        case .http(let code, let message): "Claude API가 오류를 돌려줬어요 (\(code)). \(message)"
        }
    }
}

/// Claude API에 묻고, 흘러오는 답을 모아 돌려줍니다.
struct Claude: @unchecked Sendable {
    struct Link: Equatable, Sendable { let url: String, title: String }
    struct Answer: @unchecked Sendable {
        var content: [[String: Any]] = []
        var stop = ""
        var container: String?
        var texts: [String] { content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil } }
    }

    let key: String
    let model: String
    var session: URLSession = .shared

    static func text(_ text: String) -> [String: Any] { ["type": "text", "text": text] }
    static func png(_ data: Data) -> [String: Any] {
        ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": data.base64EncodedString()]]
    }

    /// 웹을 찾아보고 정리한 글과, 찾은 페이지들.
    func research(system: String, _ question: String) async throws -> (notes: String, links: [Link]) {
        let tool: [String: Any] = ["type": "web_search_20260318", "name": "web_search", "max_uses": 5]
        let answers = try await ask(system: system, [Self.text(question)], ["tools": [tool], "output_config": ["effort": "medium"]])
        var links: [Link] = []
        func collect(_ value: Any) {
            if let list = value as? [Any] { list.forEach(collect) }
            guard let item = value as? [String: Any] else { return }
            if let url = item["url"] as? String, url.hasPrefix("https://"), !links.contains(where: { $0.url == url }) {
                links.append(.init(url: url, title: item["title"] as? String ?? ""))
            }
            item.values.forEach(collect)
        }
        answers.forEach { collect($0.content) }
        return (answers.flatMap(\.texts).joined(), links)
    }

    /// 정한 모양의 JSON으로만 답을 받습니다.
    func json<T: Decodable>(_ type: T.Type, system: String, _ content: [[String: Any]], schema: [String: Any]) async throws -> T {
        let format: [String: Any] = ["type": "json_schema", "schema": schema]
        let answers = try await ask(system: system, content, ["output_config": ["effort": "medium", "format": format]])
        guard let text = answers.last?.texts.last, let value = try? JSONDecoder().decode(T.self, from: Data(text.utf8)) else { throw ClaudeError.unreadable }
        return value
    }

    static func object(_ properties: [String: Any]) -> [String: Any] {
        ["type": "object", "additionalProperties": false, "required": properties.keys.sorted(), "properties": properties]
    }

    /// 검색이 길어져 답이 잠시 멈추면(pause_turn) 받은 것을 그대로 돌려보내 이어 갑니다.
    private func ask(system: String, _ content: [[String: Any]], _ extra: [String: Any]) async throws -> [Answer] {
        var messages: [[String: Any]] = [["role": "user", "content": content]]
        var answers: [Answer] = [], container: String?
        for _ in 0..<5 {
            var body: [String: Any] = ["model": model, "max_tokens": 32000, "stream": true, "system": system, "messages": messages, "fallbacks": "default"]
            body.merge(extra) { $1 }
            if let container { body["container"] = container }
            let answer = try await send(body)
            answers.append(answer)
            switch answer.stop {
            case "end_turn": return answers
            case "pause_turn":
                messages.append(["role": "assistant", "content": answer.content])
                container = answer.container ?? container
            case "refusal": throw ClaudeError.refused
            default: throw ClaudeError.cut
            }
        }
        throw ClaudeError.cut
    }

    private func send(_ body: [String: Any]) async throws -> Answer {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: 300)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        for (name, value) in ["content-type": "application/json", "x-api-key": key, "anthropic-version": "2026-10-21",
                              "anthropic-beta": "server-side-fallback-2026-07-01"] { request.setValue(value, forHTTPHeaderField: name) }
        for turn in 0... {
            let (bytes, response) = try await session.bytes(for: request)
            let http = response as? HTTPURLResponse
            let code = http?.statusCode ?? 0
            if code == 200 { return try await Self.gather(bytes.lines) }
            if code == 401 { throw ClaudeError.badKey }
            if code == 429 || code >= 500 {
                guard turn < 2 else { throw ClaudeError.busy }
                let wait = http?.value(forHTTPHeaderField: "retry-after").flatMap(Double.init) ?? 5
                try await Task.sleep(for: .seconds(min(wait, 60)))
                continue
            }
            var data = Data()
            for try await byte in bytes { data.append(byte) }
            let error = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
            throw ClaudeError.http(code, error?["message"] as? String ?? "")
        }
        throw ClaudeError.busy
    }

    /// 조각으로 오는 답(SSE)을 처음 모양의 블록으로 되돌립니다.
    static func gather<Lines: AsyncSequence>(_ lines: Lines) async throws -> Answer where Lines.Element == String {
        var answer = Answer(), partial = ""
        for try await line in lines where line.hasPrefix("data:") {
            guard let event = try JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else { continue }
            func container(_ value: Any?) { if let id = ((value as? [String: Any])?["container"] as? [String: Any])?["id"] as? String { answer.container = id } }
            switch event["type"] as? String {
            case "message_start": container(event["message"])
            case "content_block_start":
                partial = ""
                if let block = event["content_block"] as? [String: Any] { answer.content.append(block) }
            case "content_block_delta":
                guard !answer.content.isEmpty, let delta = event["delta"] as? [String: Any] else { continue }
                let last = answer.content.count - 1
                switch delta["type"] as? String {
                case "input_json_delta": partial += delta["partial_json"] as? String ?? ""
                case "citations_delta":
                    if let citation = delta["citation"] { answer.content[last]["citations"] = (answer.content[last]["citations"] as? [Any] ?? []) + [citation] }
                default:
                    for field in ["text", "thinking", "signature"] {
                        if let more = delta[field] as? String { answer.content[last][field] = (answer.content[last][field] as? String ?? "") + more }
                    }
                }
            case "content_block_stop":
                if !partial.isEmpty, !answer.content.isEmpty, let input = try? JSONSerialization.jsonObject(with: Data(partial.utf8)) {
                    answer.content[answer.content.count - 1]["input"] = input
                }
                partial = ""
            case "message_delta":
                container(event["delta"])
                if let stop = (event["delta"] as? [String: Any])?["stop_reason"] as? String { answer.stop = stop }
            case "error":
                let error = event["error"] as? [String: Any]
                if error?["type"] as? String == "overloaded_error" { throw ClaudeError.busy }
                throw ClaudeError.http(200, error?["message"] as? String ?? "")
            default: break
            }
        }
        return answer
    }
}

/// Claude API 키는 이 맥의 키체인에만 둡니다.
public enum APIKey {
    private static let place: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "io.github.edgar-j-shin.blogpaste", kSecAttrAccount: "claude-api-key"]

    public static func read() -> String? {
        var found: CFTypeRef?
        let query = place.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// 묻지 않고 있는지만 봅니다.
    public static var exists: Bool { SecItemCopyMatching(place as CFDictionary, nil) == errSecSuccess }

    @discardableResult
    public static func save(_ key: String) -> Bool {
        SecItemDelete(place as CFDictionary)
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty { return true }
        return SecItemAdd(place.merging([kSecValueData: Data(key.utf8)]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
