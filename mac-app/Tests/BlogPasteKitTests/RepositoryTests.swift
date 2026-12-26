import XCTest
@testable import BlogPasteKit

/// 정해 둔 답을 돌려주는 가짜 GitHub.
final class FakeGitHub: URLProtocol {
    nonisolated(unsafe) static var answers: [String: (Int, String)] = [:]
    nonisolated(unsafe) static var headers: [String: String] = [:]

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeGitHub.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let (status, body) = Self.answers[request.url!.absoluteString] ?? (404, "")
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
final class RepositoryTests: XCTestCase {
    private let raw = "https://raw.githubusercontent.com/me/blog/abc/posts"
    private var folder: URL!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        folder = .temporaryDirectory.appending(path: UUID().uuidString)
        let suite = UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
        defaults.set("me/blog", forKey: SettingKey.repository)
        FakeGitHub.headers = [:]
        FakeGitHub.answers = [
            "https://api.github.com/repos/me/blog/commits/main": (200, "abc"),
            "https://api.github.com/repos/me/blog/git/trees/abc?recursive=1": (200, """
                {"tree":[{"path":"posts/2026-12-25-a/paste/post.json"},{"path":"posts/2026-12-27-b/paste/post.json"},
                         {"path":"posts/2026-12-28-draft/post.md"},{"path":"posts/../paste/post.json"},{"path":"README.md"}]}
                """),
            "\(raw)/2026-12-25-a/paste/post.json": (200, sampleJSON),
            "\(raw)/2026-12-27-b/paste/post.json": (200, sampleJSON),
            "\(raw)/2026-12-27-b/paste/images/01.jpg": (200, "jpg"),
        ]
    }

    private func store() -> PostStore { PostStore(defaults: defaults, session: FakeGitHub.session(), cache: folder) }

    func testLoadsApprovedPostsNewestFirstWithPhotos() async throws {
        let store = store()
        await store.reload()
        XCTAssertNil(store.error)
        XCTAssertEqual(store.posts.map(\.id), ["2026-12-27-b", "2026-12-25-a"])
        XCTAssertEqual(store.selectedID, "2026-12-27-b")
        for _ in 0..<100 where store.photoFiles.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(Array(store.photoFiles.keys), [1])      // 없는 파일과 폴더를 벗어나는 이름은 건너뜀
        XCTAssertEqual(try String(contentsOf: store.photoFiles[1]!, encoding: .utf8), "jpg")
    }

    func testPostedPostIsRememberedAndSkipped() async {
        let first = store()
        await first.reload()
        first.setPosted(true, id: "2026-12-27-b")
        let second = store()
        await second.reload()
        XCTAssertEqual(second.posted, ["2026-12-27-b"])
        XCTAssertEqual(second.selectedID, "2026-12-25-a")
    }

    func testFailureKeepsListAndExplains() async {
        let store = store()
        await store.reload()
        FakeGitHub.answers["https://api.github.com/repos/me/blog/commits/main"] = (403, "")
        FakeGitHub.headers = ["x-ratelimit-reset": "1798250000"]
        await store.reload()
        XCTAssertEqual(store.posts.count, 2)
        XCTAssertTrue(store.error?.contains("한도") == true)
        FakeGitHub.answers["https://api.github.com/repos/me/blog/commits/main"] = (404, "")
        await store.reload()
        XCTAssertEqual(store.error, RepositoryError.notFound.errorDescription)
    }
}
