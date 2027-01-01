import XCTest
@testable import BlogPasteKit

/// 정해 둔 답을 SSE로 돌려주는 가짜 Claude API. 받은 요청은 모아 둡니다.
final class FakeClaude: URLProtocol {
    nonisolated(unsafe) static var requests: [[String: Any]] = []
    nonisolated(unsafe) static var headers: [String: String] = [:]
    nonisolated(unsafe) static var answer: ([String: Any]) -> (status: Int, body: String) = { _ in (404, "") }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeClaude.self]
        return URLSession(configuration: configuration)
    }

    static func sse(_ text: String, stop: String = "end_turn", before: [[String: Any]] = []) -> String {
        var events: [[String: Any]] = [["type": "message_start", "message": ["content": [Any]()]]]
        for block in before { events += [["type": "content_block_start", "content_block": block], ["type": "content_block_stop"]] }
        events.append(["type": "content_block_start", "content_block": ["type": "text", "text": ""]])
        let half = text.index(text.startIndex, offsetBy: text.count / 2)
        for piece in [text[..<half], text[half...]] { events.append(["type": "content_block_delta", "delta": ["type": "text_delta", "text": String(piece)]]) }
        events += [["type": "content_block_stop"], ["type": "message_delta", "delta": ["stop_reason": stop]], ["type": "message_stop"]]
        return events.map { "event: x\ndata: \(String(data: try! JSONSerialization.data(withJSONObject: $0), encoding: .utf8)!)\n\n" }.joined()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var data = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65536)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        }
        let body = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        Self.requests.append(body)
        Self.headers = request.allHTTPHeaderFields ?? [:]
        let (status, text) = Self.answer(body)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
final class TopicWriterTests: XCTestCase {
    private let svg = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 1200 675'><rect width='1200' height='675' fill='#ffeecc'/><text x='100' y='120' font-size='60'>배터리 관리 순서</text></svg>"
    private let paragraph = String(repeating: "추운 날에는 배터리가 빨리 줄어듭니다. ", count: 45)
    private var folder: URL!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        folder = .temporaryDirectory.appending(path: UUID().uuidString)
        defaults = UserDefaults(suiteName: UUID().uuidString)
        FakeClaude.requests = []
    }

    private func draft(_ extra: String = "") -> String {
        let blocks: [[String: Any]] = [
            ["kind": "paragraph", "text": paragraph + extra, "items": [String]()], ["kind": "heading", "text": "순서", "items": [String]()],
            ["kind": "image", "text": "관리 순서", "items": ["충전", "보온"]], ["kind": "list", "text": "", "items": ["**안쪽** 주머니에 넣기 <꼭>", "충전 미리 하기"]],
            ["kind": "image", "text": "두 번째", "items": [String]()], ["kind": "paragraph", "text": "마무리 문단입니다.", "items": [String]()],
        ]
        let data = try! JSONSerialization.data(withJSONObject: ["title": "겨울  배터리", "tags": ["#배터리", "겨울 팁", "배터리"], "blocks": blocks, "sources": ["https://a.example/1", "https://made.up/"]])
        return String(data: data, encoding: .utf8)!
    }

    /// 요청의 모양으로 단계를 가려 답합니다.
    private func answer(_ body: [String: Any], draft: String, good: Bool = true) -> (Int, String) {
        let config = body["output_config"] as? [String: Any], format = config?["format"] as? [String: Any]
        let fields = Set(((format?["schema"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]).keys)
        if body["tools"] != nil {
            return (200, FakeClaude.sse("찾은 사실", before: [["type": "web_search_tool_result", "content": [["type": "web_search_result", "url": "https://a.example/1", "title": "공식 안내"]]]]))
        }
        if fields.contains("blocks") { return (200, FakeClaude.sse(draft)) }
        let reply: [String: Any] = fields.contains("good") ? ["good": good, "svg": good ? "" : svg] : ["svg": svg]
        return (200, FakeClaude.sse(String(data: try! JSONSerialization.data(withJSONObject: reply), encoding: .utf8)!))
    }

    private func writer() -> (TopicWriter, PostStore) {
        let store = PostStore(defaults: defaults, session: FakeGitHub.session(), cache: folder.appending(path: "cache"), drafts: folder.appending(path: "posts"))
        let filler = AutoFill(browser: Browser(dataStore: .nonPersistent()), defaults: defaults)
        return (TopicWriter(store: store, filler: filler, session: FakeClaude.session(), defaults: defaults, key: { "test-key" }), store)
    }

    func testWritesPostWithPictures() async throws {
        FakeClaude.answer = { [self] in let a = answer($0, draft: draft()); return (a.0, a.1) }
        let (writer, store) = writer()
        let post = try await writer.write(topic: "겨울 배터리", pictures: 1)

        XCTAssertEqual(post.title, "겨울 배터리")
        XCTAssertEqual(post.tags, ["배터리", "겨울팁"])
        XCTAssertEqual(post.warnings, [])
        XCTAssertEqual(post.photos.map(\.no), [1])      // 부탁한 개수까지만
        XCTAssertEqual(store.selectedID, post.id)
        XCTAssertTrue(post.html.contains("<strong>안쪽</strong> 주머니에 넣기 &lt;꼭&gt;"))
        XCTAssertTrue(post.html.contains(Article.marker(1, "관리 순서")))
        XCTAssertTrue(post.html.contains("https://a.example/1"))
        XCTAssertFalse(post.html.contains("made.up"))      // 찾지 않은 주소는 싣지 않음
        XCTAssertTrue(post.text.hasSuffix(Article.disclosure))
        let file = try XCTUnwrap(store.photoFiles[1])
        XCTAssertEqual(NSImage(contentsOf: file)?.representations.first?.pixelsWide, 1200)
        let words = await Screen.words(in: file)
        XCTAssertTrue(words.contains { Screen.alike($0, "배터리 관리 순서") }, "\(words)")

        // 앱을 다시 켜도 남아 있음
        let again = PostStore(defaults: defaults, session: FakeGitHub.session(), cache: folder, drafts: folder.appending(path: "posts"))
        await again.reload()
        XCTAssertTrue(again.posts.contains { $0.id == post.id })

        XCTAssertEqual(FakeClaude.headers["x-api-key"], "test-key")
        XCTAssertEqual(FakeClaude.requests.count, 4)      // 자료, 글, 그림, 그림 확인
        XCTAssertEqual(FakeClaude.requests.first?["model"] as? String, "claude-sonnet-5-5")
    }

    func testProblemsKeepItFromPublishing() async throws {
        FakeClaude.answer = { [self] in let a = answer($0, draft: draft("[확인 필요: 가격] 문의는 me@mail.co.kr")); return (a.0, a.1) }
        let post = try await writer().0.write(topic: "주제", pictures: 3)
        XCTAssertEqual(post.warnings.count, 3)      // 그림 부족, 확인 필요, 이메일
    }

    func testContinuesAfterPause() async throws {
        FakeClaude.answer = { body in
            let first = (body["messages"] as? [Any])?.count == 1
            return (200, FakeClaude.sse(first ? "앞" : "뒤", stop: first ? "pause_turn" : "end_turn"))
        }
        let found = try await Claude(key: "k", model: "m", session: FakeClaude.session()).research(system: "s", "q")
        XCTAssertEqual(found.notes, "앞뒤")
        XCTAssertEqual(((FakeClaude.requests.last?["messages"] as? [[String: Any]])?.last?["role"]) as? String, "assistant")
    }

    func testExplainsErrors() async throws {
        let claude = Claude(key: "k", model: "m", session: FakeClaude.session())
        for (status, body, expected) in [(401, "", ClaudeError.badKey), (400, #"{"error":{"message":"no credit"}}"#, .http(400, "no credit")),
                                         (200, FakeClaude.sse("x", stop: "refusal"), .refused), (200, FakeClaude.sse("x", stop: "max_tokens"), .cut)] {
            FakeClaude.answer = { _ in (status, body) }
            do { _ = try await claude.research(system: "", ""); XCTFail() } catch { XCTAssertEqual(error as? ClaudeError, expected) }
        }
    }

    func testRejectsUnsafeDrawings() async throws {
        for bad in ["<svg><script>1</script></svg>", "<svg><image href='https://x.y/a.png'/></svg>", "<svg onload='x()'></svg>", "<svg><rect></svg>", "그림", "<svg><rect fill='url(https://x.y)'/></svg>"] {
            let png = try await Drawing.png(svg: bad)
            XCTAssertNil(png, bad)
        }
    }

    func testFindsPictureLineAndArrival() {
        func line(_ text: String, _ y: CGFloat) -> Screen.Line { .init(text: text, box: CGRect(x: 200, y: y, width: 400, height: 20), words: [], numbers: []) }
        func screen(_ lines: Screen.Line...) -> Screen { Screen(size: CGSize(width: 1000, height: 800), lines: lines) }
        let marker = Article.marker(2, "관리 순서")
        XCTAssertEqual(AutoFill.place(of: marker, on: screen(line("▼ 사진 01 넣기: 앞 그림 (넣은 뒤 이 줄은 지우기)", 300), line("V 사진 02 넣기: 관리 순서 (넣은 뒤 이 줄은 지우기)", 500)))?.minY, 500)
        XCTAssertNil(AutoFill.place(of: marker, on: screen(line("추운 날에는 배터리가 빨리 줄어듭니다", 300), line(marker, 120))))      // 본문, 도구 막대에 가린 줄
        XCTAssertEqual(AutoFill.place(of: marker, on: screen(line(marker, 300), line("겨울철 배터리 관리 순서", 500), line("관리 순서", 560)))?.minY, 300)      // 그림 설명과 비슷한 소제목
        let before = screen(line("배터리 관리 순서를 알아봅니다", 300), line("다음 문단의 첫 줄입니다", 400))
        XCTAssertFalse(AutoFill.landed(["충전하고 보온하기"], before: before, now: before, at: 350))
        XCTAssertTrue(AutoFill.landed(["충전하고 보온하기"], before: before, now: screen(line("충전하고 보온하기", 420)), at: 350))
        XCTAssertFalse(AutoFill.landed([], before: before, now: before, at: 350))
        let stew = line("끓이는 기본 김치찌개를 재료부터 순서대로 정리합니다", 128)      // 그림 속 말이 본문에도 있을 때
        XCTAssertFalse(AutoFill.landed(["김치찌개"], before: screen(stew), now: screen(stew), at: 350))
        XCTAssertTrue(AutoFill.landed(["김치찌개"], before: screen(stew), now: screen(stew, line("김치찌개", 404)), at: 350))
        XCTAssertTrue(AutoFill.landed([], before: before, now: screen(line("다음 문단의 첫 줄입니다", 700)), at: 350))
    }
}
