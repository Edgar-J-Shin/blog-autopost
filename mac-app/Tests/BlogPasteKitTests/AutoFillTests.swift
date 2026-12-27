import XCTest
@testable import BlogPasteKit

/// 화면에서 읽은 글자만으로 하는 판단. 실제로 누르는 흐름은 앱에서 따로 확인합니다.
@MainActor
final class AutoFillTests: XCTestCase {
    private func line(_ text: String, _ x: CGFloat, _ y: CGFloat, width: CGFloat = 60) -> Screen.Line {
        func pieces(_ pattern: Regex<Substring>) -> [Screen.Piece] {
            text.matches(of: pattern).map { match in
                let start = CGFloat(text.distance(from: text.startIndex, to: match.range.lowerBound)) / CGFloat(text.count)
                let length = CGFloat(match.output.count) / CGFloat(text.count)
                return .init(text: String(match.output), box: CGRect(x: x + start * width, y: y, width: length * width, height: 20))
            }
        }
        return .init(text: text, box: CGRect(x: x, y: y, width: width, height: 20), words: pieces(/\S+/), numbers: pieces(/[0-9]+/))
    }

    private func screen(_ lines: Screen.Line...) -> Screen { Screen(size: CGSize(width: 1000, height: 800), lines: lines) }

    func testNeverPicksFinalPublishButton() {
        XCTAssertNotNil(AutoFill.publishOpener(on: screen(line("저장 발행", 880, 20))))
        // 발행 창이 열려 있으면 위의 버튼도 누르지 않음
        XCTAssertNil(AutoFill.publishOpener(on: screen(line("발행", 900, 20), line("현재 예약", 700, 500), line("발행", 900, 600))))
        XCTAssertNil(AutoFill.publishOpener(on: screen(line("발행", 900, 20), line("#태그 입력 (최대 30개)", 700, 400))))
        // 창 안의 버튼 하나만 읽힌 경우
        XCTAssertNil(AutoFill.publishOpener(on: screen(line("발행", 900, 600))))
        XCTAssertNil(AutoFill.publishOpener(on: screen(line("발행", 900, 20), line("발행", 900, 600))))
        XCTAssertNil(AutoFill.publishOpener(on: screen(line("발행", 100, 20))))
        // 잘못 읽어도 저장 버튼 옆이면 찾고, 아니면 누르지 않음
        XCTAssertNotNil(AutoFill.publishOpener(on: screen(line("저장", 820, 20), line("발햄", 920, 20))))
        XCTAssertNil(AutoFill.publishOpener(on: screen(line("발햄", 920, 20))))
        XCTAssertNil(AutoFill.publishOpener(on: screen(line("저장", 820, 20), line("발햄", 920, 600))))
    }

    /// 실제 발행 창의 배치. 예약 안내가 보일 때만, 예약 시각 아래의 버튼 하나만 고릅니다.
    func testFinalButtonOnlyWhenReserved() {
        let row = CGRect(x: 765, y: 648, width: 100, height: 20)
        let top = line("발행", 1107, 113), choice = line("현재 예약", 777, 576, width: 120), note = line("설정한 시간으로 예약 발행됩니다.", 774, 607, width: 165)
        let button = line("✓ 발행", 1060, 729), heading = line("발행 시간", 662, 576), body = line("발행을 직접 하기로 하면", 181, 730, width: 300)
        XCTAssertEqual(AutoFill.finalButton(on: screen(top, heading, choice, note, body, line("공지사항으로 등록", 687, 729, width: 90), button), below: row)?.minX, 1060)
        XCTAssertNil(AutoFill.finalButton(on: screen(top, heading, choice, body, button), below: row))      // 바로 공개될 수 있음
        XCTAssertNil(AutoFill.finalButton(on: screen(top, heading, choice, note, body), below: row))
        XCTAssertNil(AutoFill.finalButton(on: screen(top, choice, note, button, line("발행", 900, 780)), below: row))
        XCTAssertNil(AutoFill.finalButton(on: screen(top, note, button), below: row))      // 발행 창이 닫혔을 수 있음
    }

    func testRecognizesTheRightPost() throws {
        let sentence = "발행을 직접 하기로 하면 붙여넣기가 새 변수가 됩니다."
        let post = try Post(id: "a", json: Data(sampleJSON.replacingOccurrences(of: #""text":"본문""#, with: "\"text\":\"\(sentence)\"").utf8))
        XCTAssertEqual(post.text, sentence)
        XCTAssertTrue(AutoFill.shows(post, on: screen(line("발행을 직접 하기로 하면 붙여넣기가 새", 180, 300, width: 400))))      // 발행 창에 가려 잘림
        XCTAssertFalse(AutoFill.shows(post, on: screen(line("전혀 다른 여행 이야기를 적었습니다", 180, 300, width: 400))))
    }

    /// 본문과 발행 창의 글이 한 줄로 읽혀도 태그 칸만 짚는지.
    func testTagInputIsNotConfusedWithBody() throws {
        let merged = line("발행을 직접 하기로 하면 #태그 입력 (최대 30개)", 100, 400, width: 800)
        let box = try XCTUnwrap(AutoFill.tagInput(on: screen(merged, line("현재", 560, 440))))
        XCTAssertGreaterThan(box.minX, 450)
        XCTAssertNotNil(AutoFill.tagInput(on: screen(merged, line("발행 시간즁0 현재O 예약", 500, 440, width: 200))))      // 동그라미를 글자로 읽음
        XCTAssertNil(AutoFill.tagInput(on: screen(line("태그 입력 방법을 알아봅니다", 100, 400, width: 300))))      // 발행 창이 닫혀 있음
    }

    func testReadsSchedule() {
        let split = AutoFill.schedule(on: screen(line("2026. 12. 27", 700, 520, width: 90), line("22", 810, 520, width: 20), line("10", 860, 520, width: 20)))
        XCTAssertEqual(split?.day, [2026, 12, 27])
        XCTAssertEqual(split?.time.map(\.value), [22, 10])
        XCTAssertEqual(AutoFill.schedule(on: screen(line("2026. 12. 27 09 시 30 분", 700, 520, width: 200)))?.time.map(\.value), [9, 30])
        XCTAssertNil(AutoFill.schedule(on: screen(line("2026. 12. 27", 700, 520))))
        XCTAssertEqual(AutoFill.schedule(on: screen(line("2026. 12.27", 700, 520), line("22 ☆ : 404", 810, 520, width: 90)))?.time.map(\.value), [22, 40])
        XCTAssertEqual(AutoFill.schedule(on: screen(line("2026. 12. 29 09 : 008", 700, 520, width: 200)))?.time.map(\.value), [9, 0])
        XCTAssertEqual(AutoFill.schedule(on: screen(line("2026. 12. 29", 700, 520), line("09 4 : 00", 810, 520)))?.time.map(\.value), [9, 0])
    }

    func testFindsDayFromPartlyReadCalendar() throws {
        // 2027년 1월 1일은 금요일. 한 자리 숫자를 못 읽고 하나를 잘못 읽은 달력
        var numbers = (10...31).map { day -> Screen.Piece in
            let index = 5 + day - 1
            return .init(text: "\(day)", box: CGRect(x: 100 + CGFloat(index % 7) * 30, y: 200 + CGFloat(index / 7) * 28, width: 14, height: 12))
        }
        numbers.append(.init(text: "2", box: CGRect(x: 100, y: 320, width: 8, height: 12)))
        let grid = try XCTUnwrap(MonthGrid(year: 2027, month: 1, numbers: numbers))
        XCTAssertEqual(grid.center(of: 1).x, 107 + 150, accuracy: 1)
        XCTAssertEqual(grid.center(of: 1).y, 206, accuracy: 1)
        XCTAssertEqual(grid.lastColumnX, 107 + 180, accuracy: 1)
        XCTAssertNil(MonthGrid(year: 2027, month: 1, numbers: Array(numbers.prefix(4))))
        XCTAssertNil(MonthGrid(year: 2027, month: 2, numbers: numbers))      // 다른 달이면 칸이 맞지 않음
    }

    func testAlikeForgivesMisreading() {
        XCTAssertTrue(Screen.alike("네이버 블로그 글 자동화에서 발헹을 뺀 이유", "네이버 블로그 글 자동화에서 발행을 뺀 이유"))
        XCTAssertFalse(Screen.alike("도움말과 단축키 보기", "네이버 블로그 글 자동화에서 발행을 뺀 이유"))
    }

    func testDoesNothingOutsideWritePage() async throws {
        let post = try Post(id: "a", json: Data(sampleJSON.utf8))
        let filler = AutoFill(browser: Browser(dataStore: .nonPersistent()), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        filler.fillAll(post, at: .now.addingTimeInterval(86400))
        for _ in 0..<50 where filler.isWorking { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(filler.state, .stopped("글쓰기 화면에서 벗어나 멈췄어요."))
    }

    func testOnePostADay() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set([AutoFill.today(), "다른 글"], forKey: "autoFilled")
        let filler = AutoFill(browser: Browser(dataStore: .nonPersistent()), defaults: defaults)
        filler.fillAll(try Post(id: "a", json: Data(sampleJSON.utf8)), at: .now.addingTimeInterval(86400))
        XCTAssertFalse(filler.isWorking)
    }

    func testPublishTime() throws {
        let post = try Post(id: "a", json: Data(sampleJSON.utf8))
        let nine = post.scheduleAt      // 12월 26일 09:00
        XCTAssertEqual(Post.soon(now: nine), nine.addingTimeInterval(600))
        XCTAssertEqual(Post.soon(now: nine.addingTimeInterval(61)), nine.addingTimeInterval(1200))
        XCTAssertEqual(Post.text(Post.soon(now: Post.change(nine, .hour, to: 23).addingTimeInterval(55 * 60))), "12월 27일(일) 00:10")
        XCTAssertEqual(Post.text(Post.change(Post.change(nine, .hour, to: 21), .minute, to: 40)), "12월 26일(토) 21:40")

        let filler = AutoFill(browser: Browser(dataStore: .nonPersistent()), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        filler.fillAll(post, at: .now)
        XCTAssertFalse(filler.isWorking)
    }
}
