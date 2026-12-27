import XCTest
@testable import BlogPasteKit

final class PostTests: XCTestCase {
    /// 파이썬이 저장소에 만들어 둔 실제 자료를 앱이 읽을 수 있는지.
    func testReadsEveryPostInRepository() throws {
        let posts = URL(filePath: #filePath).appending(path: "../../../../posts").standardizedFileURL
        let files = try FileManager.default.contentsOfDirectory(at: posts, includingPropertiesForKeys: nil)
            .map { $0.appending(path: "paste/post.json") }
            .filter { FileManager.default.fileExists(atPath: $0.path()) }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let post = try Post(id: "x", json: Data(contentsOf: file))
            XCTAssertFalse(post.title.isEmpty)
            XCTAssertTrue(post.html.contains("<p>"))
        }
    }

    func testScheduleIsKoreanTime() throws {
        let post = try Post(id: "x", json: Data(sampleJSON.utf8))
        XCTAssertEqual(Post.text(post.scheduleAt), "12월 26일(토) 09:00")
        XCTAssertEqual(post.tagLine, "#가 #나")
    }

    func testWritePage() {
        XCTAssertEqual(writePageURL(blogID: " my_id ").absoluteString, "https://blog.naver.com/my_id/postwrite")
        XCTAssertEqual(writePageURL(blogID: "a/../b").absoluteString, "https://blog.naver.com/")
    }
}

let sampleJSON = """
{"title":"제목","tags":["가","나"],"schedule_at":"2026-12-26T09:00:00+09:00","html":"<p>본문</p>","text":"본문",
 "images":[{"no":1,"file":"images/01.jpg","alt":"그림"},{"no":2,"file":null,"alt":"없음"},{"no":3,"file":"images/../../x.jpg","alt":"이상함"}],
 "warnings":[]}
"""
