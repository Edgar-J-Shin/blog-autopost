import AppKit
import BlogPasteKit
func say(_ s: String) { let h = FileHandle(forWritingAtPath: "/tmp/probe.txt")!; h.seekToEndOfFile(); h.write(Data((s + "\n").utf8)) }

final class StubClaude: URLProtocol {
    static func session() -> URLSession { let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [StubClaude.self]; return URLSession(configuration: c) }
    static func sse(_ text: String) -> Data {
        let events: [[String: Any]] = [["type": "content_block_start", "content_block": ["type": "text", "text": text]], ["type": "message_delta", "delta": ["stop_reason": "end_turn"]]]
        return Data(events.map { "data: \(String(data: try! JSONSerialization.data(withJSONObject: $0), encoding: .utf8)!)\n\n" }.joined().utf8)
    }
    nonisolated(unsafe) static var drawn = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var data = Data(); if let s = request.httpBodyStream { s.open(); var b = [UInt8](repeating: 0, count: 65536); while case let n = s.read(&b, maxLength: b.count), n > 0 { data.append(b, count: n) } }
        let body = String(decoding: data, as: UTF8.self)
        var text = "자료"
        if body.contains("\"blocks\"") { text = try! String(contentsOfFile: "/tmp/draft.json", encoding: .utf8) }
        else if body.contains("\"good\"") { text = "{\"good\":true,\"svg\":\"\"}" }
        else if body.contains("\"svg\"") { Self.drawn += 1; let svg = try! String(contentsOfFile: "/tmp/pic\(Self.drawn).svg", encoding: .utf8); text = String(data: try! JSONSerialization.data(withJSONObject: ["svg": svg]), encoding: .utf8)! }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.sse(text)); client?.urlProtocolDidFinishLoading(self)
    }
}
func today() -> String { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Seoul")!; let d = c.dateComponents([.year, .month, .day], from: .now); return "[\(d.year!),\(d.month!),\(d.day!)]" }
extension AppDelegate {
    func probe() async {
        FileManager.default.createFile(atPath: "/tmp/probe.txt", contents: nil)
        let page = try! String(contentsOfFile: "/tmp/editor.html", encoding: .utf8)
        var seoul = Calendar(identifier: .gregorian); seoul.timeZone = TimeZone(identifier: "Asia/Seoul")!
        func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ n: Int) -> Date { seoul.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: n))! }
        for _ in 0..<40 where store.selected == nil { try? await Task.sleep(for: .milliseconds(500)) }
        guard let post = store.selected else { return say("no post: \(store.error ?? "")") }
        func run(_ name: String, _ start: String, _ go: () -> Void, during: () async -> Void = {}) async {
            browser.webView.loadHTMLString(page.replacingOccurrences(of: "__S__", with: start), baseURL: URL(string: "https://blog.naver.com/test/postwrite"))
            NSApp.activate()
            for _ in 0..<40 { try? await Task.sleep(for: .milliseconds(250)); if browser.isWriting { break } }
            try? await Task.sleep(for: .seconds(1))
            let began = Date(); go(); await during()
            var last = ""
            while filler.isWorking { try? await Task.sleep(for: .milliseconds(200)); let now = "\(filler.state)"; if now != last { say("  \(String(format: "%.0f", Date().timeIntervalSince(began))) \(now)"); last = now } }
            AutoFill.misses.forEach { say("     " + $0) }; AutoFill.misses = []
            say("[\(name)] \(filler.state)"); say("   \((try? await browser.webView.evaluateJavaScript("SUM()")) as? String ?? "js failed")")
        }
        // 실제로 만든 글을 시험용 페이지에 발행까지
        UserDefaults.standard.removeObject(forKey: "autoFilled")
        browser.webView.loadHTMLString(page.replacingOccurrences(of: "__S__", with: today()), baseURL: URL(string: "https://blog.naver.com/test/postwrite"))
        NSApp.activate()
        for _ in 0..<40 { try? await Task.sleep(for: .milliseconds(250)); if browser.isWriting { break } }
        say("post \(post.id) pictures \(store.photoFiles.count)")
        let began = Date(); var last = "", shot = false
        filler.fillAll(post, at: Post.soon(), pictures: store.photoFiles) { self.store.setPosted(true, id: post.id) }
        while filler.isWorking {
            try? await Task.sleep(for: .milliseconds(200)); let now = "\(filler.state)"
            if now != last { say("  \(String(format: "%.0f", Date().timeIntervalSince(began))) \(now)"); last = now }
            if now.contains("태그를 넣고"), !shot { shot = true; say("SHOT1") }
        }
        AutoFill.misses.forEach { say("     " + $0) }; AutoFill.misses = []
        say("[live post] \(filler.state)"); say("   \((try? await browser.webView.evaluateJavaScript("SUM()")) as? String ?? "js failed")")
        say("END")
    }
}
