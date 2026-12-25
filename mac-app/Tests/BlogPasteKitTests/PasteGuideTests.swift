import XCTest
@testable import BlogPasteKit

@MainActor
final class PasteGuideTests: XCTestCase {
    private var board: NSPasteboard!
    private var guide: PasteGuide!
    private var post: Post!

    override func setUp() async throws {
        board = .withUniqueName()
        guide = PasteGuide(defaults: UserDefaults(suiteName: UUID().uuidString)!, pasteboard: board, delay: .milliseconds(30))
        post = try Post(id: "x", json: Data(sampleJSON.utf8))
    }

    override func tearDown() async throws { board.releaseGlobally() }

    private func paste() async throws {
        guide.pasted()
        try await Task.sleep(for: .milliseconds(200))
    }

    func testEachPasteBringsNextItem() async throws {
        guide.begin(post)
        XCTAssertEqual(board.string(forType: .string), "제목")
        guide.pasted()
        XCTAssertEqual(board.string(forType: .string), "제목")      // 웹뷰가 읽어 갈 때까지 그대로
        try await paste()      // 연달아 눌러도 한 칸만
        XCTAssertEqual(guide.step, .body)
        XCTAssertEqual(board.string(forType: .html), "<p>본문</p>")
        try await paste()
        XCTAssertEqual(board.string(forType: .string), "#가 #나")
        XCTAssertNil(board.string(forType: .html))
        try await paste()
        XCTAssertTrue(guide.isFinished)
        try await paste()
        XCTAssertEqual(board.string(forType: .string), "#가 #나")
    }

    func testOtherCopiesAreNotOverwritten() async throws {
        guide.begin(post)
        Clipboard.copy(text: "내가 복사한 것", to: board)
        try await paste()
        XCTAssertEqual(board.string(forType: .string), "내가 복사한 것")
        guide.copy(.title, of: post)
        guide.pasted()
        Clipboard.copy(text: "그사이 복사한 것", to: board)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(board.string(forType: .string), "그사이 복사한 것")
    }

    func testOffMeansOnlyButtonsCopy() async throws {
        guide.isAutomatic = false
        Clipboard.copy(text: "원래 있던 것", to: board)
        guide.begin(post)
        XCTAssertEqual(board.string(forType: .string), "원래 있던 것")
        guide.copy(.title, of: post)
        try await paste()
        XCTAssertEqual(board.string(forType: .string), "제목")
    }
}
