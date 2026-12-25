import WebKit
import XCTest
@testable import BlogPasteKit

/// 실제 WKWebView에 시험용 페이지를 띄워 확인합니다. 주소만 글쓰기 화면과 같게 두고 네이버에는 접속하지 않습니다.
@MainActor
final class BrowserTests: XCTestCase {
    private var browser: Browser!
    private var window: NSWindow!

    override func setUp() async throws {
        _ = NSApplication.shared
        browser = Browser(dataStore: .nonPersistent(), settle: .milliseconds(200))
        window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = browser.webView
        window.makeKeyAndOrderFront(nil)
        browser.webView.loadHTMLString("""
            <div id="editor" contenteditable></div>
            <script>
              document.addEventListener("paste", (e) => {
                window.pastedHTML = e.clipboardData.getData("text/html");
                window.pastedText = e.clipboardData.getData("text/plain");
              });
            </script>
            """, baseURL: writePageURL(blogID: "test"))
        try await wait { self.browser.isWriting }
    }

    override func tearDown() async throws { window.close() }

    private func wait(_ condition: () async throws -> Bool) async throws {
        for _ in 0..<250 {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("시간 안에 끝나지 않았습니다")
    }

    private func js(_ code: String) async throws -> String { "\(try await browser.webView.evaluateJavaScript(code) ?? "")" }

    func testCopiedBodyArrivesWithFormatting() async throws {
        let html = #"<p><strong><span style="font-size:24px">큰 제목</span></strong></p><p><br></p><p style="background-color:#f5f5f5">a<br>b</p><ul><li>하나</li></ul><p><a href="https://example.com/x">링크</a></p>"#
        XCTAssertTrue(Clipboard.copy(text: "큰 제목", html: html))
        _ = try await js("document.getElementById('editor').focus(); 1")
        window.makeFirstResponder(browser.webView)
        browser.webView.perform(#selector(NSText.paste(_:)), with: nil)
        try await wait { try await self.js("window.pastedHTML || ''") != "" }

        let received = try await js("pastedHTML")
        print("받은 HTML:", received)
        for piece in ["font-size: ?24px", "큰 제목", "<li", "하나", #"href="https://example.com/x""#, "<br"] {
            XCTAssertNotNil(received.range(of: piece, options: .regularExpression), piece)
        }
        let text = try await js("pastedText")
        XCTAssertEqual(text, "큰 제목")
        let size = try await js("getComputedStyle([...document.querySelectorAll('#editor *')].find(e => e.textContent === '큰 제목' && !e.children.length)).fontSize")
        XCTAssertEqual(size, "24px")
    }

    /// 편집 메뉴의 붙여넣기가 글쓰기 화면으로 갈 때만 한 번 알아차리는지.
    func testPasteCommandIsNoticedOnlyInWritePage() async throws {
        let menu = NSMenu()
        let item = menu.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        item.target = browser.webView
        var count = 0
        browser.onPaste = { count += 1 }

        window.makeFirstResponder(nil)
        menu.performActionForItem(at: 0)
        XCTAssertEqual(count, 0)

        window.makeFirstResponder(browser.webView)
        menu.performActionForItem(at: 0)
        XCTAssertEqual(count, 1)

        browser.webView.loadHTMLString("로그인", baseURL: URL(string: "https://nid.naver.com/"))
        try await wait { !self.browser.isWriting && !self.browser.webView.isLoading }
        window.makeFirstResponder(browser.webView)
        menu.performActionForItem(at: 0)
        XCTAssertEqual(count, 1)
    }

    /// 로그인 전에는 글쓰기 화면이 다 열린 뒤에 스크립트로 로그인 화면에 넘어갑니다.
    func testPassingThroughToLoginIsNotWriting() async throws {
        var seen: [Bool] = []
        let watch = browser.$isWriting.dropFirst().sink { seen.append($0) }
        browser.webView.loadHTMLString("<script>onload = () => setTimeout(() => { location.href = 'about:blank' }, 50)</script>",
                                       baseURL: writePageURL(blogID: "test"))
        try await wait { self.browser.url?.absoluteString == "about:blank" }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(seen.contains(true))
        watch.cancel()
    }

    func testPopupOpensInWindowAndCloses() async throws {
        _ = try await js("window.child = window.open('about:blank', 'p', 'width=500,height=400'); child.document.title = '사진'; 1")
        try await wait { self.browser.popups.count == 1 }
        let popup = browser.popups[0]
        XCTAssertEqual(popup.contentView?.frame.size, NSSize(width: 500, height: 400))
        try await wait { popup.title.contains("사진") }
        _ = try await js("child.close(); 1")
        try await wait { self.browser.popups.isEmpty }
    }

    func testOtherAppLinksAreIgnored() async throws {
        _ = try await js("location.href = 'someapp://open'; 1")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(browser.url?.host(), "blog.naver.com")
        XCTAssertNil(browser.error)
    }

    func testUserAgentNamesSafariAndThisApp() async throws {
        let agent = try await js("navigator.userAgent")
        XCTAssertNotNil(agent.range(of: #"Version/\d+\.0 Safari/605\.1\.15 BlogPaste/1\.0$"#, options: .regularExpression), agent)
    }

    func testCookiesAreKeptOnDisk() {
        XCTAssertTrue(Browser().webView.configuration.websiteDataStore.isPersistent)
    }
}

/// 시험 프로세스는 맨 앞 앱이 될 수 없어 늘 활성 창인 것처럼 답합니다.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}
