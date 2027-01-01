import AppKit
import WebKit

/// 승인한 글을 글쓰기 화면에 채웁니다: 제목 → 본문 → 발행 창 → 태그 → 예약 시각 → (고르면) 발행 버튼.
///
/// 지키는 것
/// - 페이지에 스크립트를 넣거나 내부 주소를 부르지 않고, 화면에 보이는 곳을 누르기만 합니다.
/// - 한 단계마다 화면을 다시 읽어 확인하고, 예상과 다르면 더 누르지 않고 멈춥니다.
/// - 사람이 버튼을 눌렀을 때만, 하루에 글 하나만 채웁니다.
/// - 발행 버튼은 고른 시각으로 예약된 것이 화면에 보일 때만, 한 번만 누릅니다. 바로 공개되는 발행은 하지 않습니다.
@MainActor
public final class AutoFill: ObservableObject {
    public enum State: Equatable { case idle, working(String), stopped(String), done(String) }

    struct Halt: Error { let message: String; init(_ message: String) { self.message = message } }

    /// 화면에서 찾는 글자. 네이버가 문구를 바꾸면 여기만 고칩니다.
    enum Label {
        static let title = "제목"
        static let body = ["글감과 함께", "일상을 기록", "본문에"]
        static let unfinished = "작성 중인 글이"
        static let publish = "발행"
        static let save = "저장"
        static let tagInput = "태그 입력"
        static let now = "현재"
        static let reserve = "예약"
        static let reserved = "설정한 시간으로 예약 발행됩니다"
    }

    @Published public private(set) var state = State.idle
    public var isWorking: Bool { if case .working = state { true } else { false } }

    private let browser: Browser
    private let defaults: UserDefaults
    private let hand: Hand
    private var task: Task<Void, Never>?
    private var clicks: Any?
    private var web: WKWebView { browser.webView }

    public init(browser: Browser, defaults: UserDefaults = .standard) {
        self.browser = browser
        self.defaults = defaults
        hand = Hand(web: browser.webView)
    }

    // 시작과 멈춤 -------------------------------------------------------------

    /// 제목부터 예약 시각까지. 사진이 있는 글은 본문까지만 넣고 사진을 기다립니다.
    /// publishing을 주면 마지막 발행 버튼까지 누릅니다. 누르기 바로 전에 불러 줍니다.
    /// pictures에 그림 파일이 모두 있으면 본문의 표시 줄마다 그림도 넣습니다.
    public func fillAll(_ post: Post, at date: Date, pictures: [Int: URL] = [:], publishing: (@MainActor () -> Void)? = nil) {
        run(post, at: date) {
            try await self.fillText(post)
            if !post.photos.isEmpty {
                guard post.photos.allSatisfy({ pictures[$0.no] != nil }) else { return "제목과 본문을 넣었어요. 사진을 넣은 뒤 아래 버튼을 누르세요." }
                try await self.fillPictures(post, pictures)
            }
            return try await self.finishPost(post, at: date, publishing)
        }
    }

    public func fillTagsAndTime(_ post: Post, at date: Date, publishing: (@MainActor () -> Void)? = nil) {
        run(post, at: date) { try await self.finishPost(post, at: date, publishing) }
    }

    private func finishPost(_ post: Post, at date: Date, _ publishing: (@MainActor () -> Void)?) async throws -> String {
        let row = try await fillPublish(post, at: date)
        guard let publishing else {
            defaults.set(started, forKey: "autoFilled")
            return "모두 넣었어요. 제목, 본문, 태그, 예약 시각을 확인하고 발행 버튼을 직접 누르세요."
        }
        return try await publish(post, at: date, row: row, publishing)
    }

    public func stop(_ reason: String = "멈췄어요. 이미 들어간 내용은 화면에 남아 있어요.") {
        guard isWorking else { return }
        task?.cancel()
        finish(.stopped(reason))
    }

    private func run(_ post: Post, at date: Date, _ work: @escaping () async throws -> String) {
        guard !isWorking else { return }
        if let reason = used(except: post.id) { return state = .stopped(reason) }
        guard date > .now.addingTimeInterval(180) else {
            return state = .stopped("예약 시각이 지났거나 너무 가까워요. 조금 더 뒤로 고친 뒤 다시 눌러 주세요.")
        }
        state = .working("화면을 읽고 있어요.")
        // 앱이 보내는 클릭은 창으로 바로 가므로, 여기에 잡히는 것은 사람의 클릭뿐입니다.
        clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window === self.web.window, self.web.bounds.contains(self.web.convert(event.locationInWindow, from: nil)) {
                    self.stop("화면을 직접 누르셔서 멈췄어요.")
                }
            }
            return event
        }
        task = Task {
            do {
                let message = try await work()
                guard !Task.isCancelled else { return }
                finish(.done(message))
            } catch is CancellationError {
            } catch let halt as Halt {
                if !Task.isCancelled { finish(.stopped(halt.message)) }
            } catch {
                if !Task.isCancelled { finish(.stopped("화면을 읽지 못했어요. \(error.localizedDescription)")) }
            }
        }
        started = [Self.today(), post.id]
    }

    /// 빈 화면을 채울 수 있는 상태인지. 창이 맨 앞에 있어야 합니다.
    public var isReady: Bool { !isWorking && browser.isWriting && web.window?.isKeyWindow == true && web.window?.attachedSheet == nil }
    /// 오늘 몫을 이미 썼으면 그 이유.
    public var usedToday: String? { used(except: nil) }

    private func used(except id: String?) -> String? {
        guard let last = defaults.stringArray(forKey: "autoFilled"), last.first == Self.today(), last.last != id else { return nil }
        return "오늘은 이미 다른 글을 올렸어요. 자동으로 올리는 것은 하루에 글 하나만 해요."
    }

    private var started: [String] = []

    public static var misses: [String] = []

    static func today() -> String {
        let day = MonthGrid.calendar.dateComponents([.year, .month, .day], from: .now)
        return "\(day.year!)-\(day.month!)-\(day.day!)"
    }

    private func finish(_ state: State) {
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
        self.state = state
    }

    // 단계 -------------------------------------------------------------------

    private func fillText(_ post: Post) async throws {
        let empty = try await look("빈 글쓰기 화면인지 확인하고 있어요.", tries: 3) { screen -> CGPoint? in
            if !screen.find(Label.unfinished).isEmpty {
                throw Halt("쓰던 글이 있다는 안내가 떠 있어요. 이어서 쓸지 먼저 고른 뒤 다시 눌러 주세요.")
            }
            // 도구 막대에도 같은 말이 있을 수 있어 가장 큰 글자를 고릅니다.
            guard let title = screen.exact(Label.title).max(by: { $0.height < $1.height }),
                  Self.emptyBody(on: screen, below: title.midY) != nil else { return nil }
            return title.center
        }
        guard let empty else { throw Halt("빈 제목 칸과 본문 칸을 찾지 못했어요. 새 글쓰기 화면을 열고 도움말 창은 닫아 주세요.") }

        try await act("제목을 넣고 있어요.") { try await self.hand.click(empty); try await self.hand.paste(post.title) }
        guard try await look("제목을 확인하고 있어요.", { $0.resembling(post.title).first { abs($0.box.midY - empty.y) < 80 } }) != nil else {
            throw Halt("제목이 들어갔는지 확인하지 못해 멈췄어요. 화면을 봐 주세요.")
        }
        // 제목이 두 줄이 되면 본문 칸이 내려가므로 다시 찾습니다.
        guard let body = try await look("본문 칸을 찾고 있어요.", { Self.emptyBody(on: $0, below: empty.y) }) else { throw Halt("본문 칸을 찾지 못해 제목까지만 넣었어요.") }
        try await act("본문을 넣고 있어요.") { try await self.hand.click(body.center); try await self.hand.paste(post.text, html: post.html) }
        guard try await look("본문을 확인하고 있어요.", { Self.shows(post, on: $0) ? true : nil }) != nil else { throw Halt("본문이 들어갔는지 확인하지 못해 멈췄어요. 화면을 봐 주세요.") }
    }

    // 그림 -------------------------------------------------------------------

    /// 본문의 "▼ 사진 01 넣기" 줄을 지우고 그 자리에 그림을 붙여 넣습니다.
    /// 아래쪽부터 넣으면 아직 남은 위쪽 줄의 자리가 바뀌지 않습니다.
    private func fillPictures(_ post: Post, _ pictures: [Int: URL]) async throws {
        try await scroll(by: 500, doing: "본문 끝으로 가고 있어요.") { _ in false }
        for (i, photo) in post.photos.reversed().enumerated() {
            let doing = "그림을 넣고 있어요. (\(i + 1)/\(post.photos.count))", marker = Article.marker(photo.no, photo.alt)
            guard let file = pictures[photo.no] else { continue }
            let words = await Screen.words(in: file)
            guard try await scroll(by: -260, doing: doing, until: { Self.place(of: marker, on: $0) != nil }),
                  let line = try await look(doing, { Self.place(of: marker, on: $0) }) else { throw Halt("그림을 넣을 줄을 찾지 못해 멈췄어요. 남은 그림은 직접 넣어 주세요.") }

            try await act(doing) { try await self.hand.click(line.center, times: 3); try await self.hand.pressDelete() }
            guard let before = try await look(doing, { screen -> Screen? in
                Self.place(of: marker, on: screen).map { abs($0.midY - line.midY) < 20 } == true ? nil : screen
            }) else { throw Halt("그림 자리의 안내 줄을 지우지 못해 멈췄어요. 남은 그림은 직접 넣어 주세요.") }

            try await act(doing) { try await self.hand.paste(image: file) }
            guard try await look(doing, tries: 20, { Self.landed(words, before: before, now: $0, at: line.midY) ? true : nil }) != nil else {
                throw Halt("그림이 들어갔는지 확인하지 못해 멈췄어요. 화면을 봐 주세요.")
            }
        }
    }

    /// 끝에 닿거나 until이 참이 될 때까지 굴립니다. until이 참이 됐는지를 돌려줍니다.
    @discardableResult
    private func scroll(by distance: CGFloat, doing: String, until found: @escaping (Screen) -> Bool) async throws -> Bool {
        var last: [String] = []
        for _ in 0..<60 {
            guard let screen = try await look(doing, tries: 1, { $0 }) else { return false }
            if found(screen) { return true }
            let lines = screen.lines.map { "\($0.text)\(Int($0.box.midY))" }
            if lines == last { return false }
            last = lines
            try await act(doing) { try await self.hand.scroll(by: distance, at: CGPoint(x: screen.size.width * 0.35, y: screen.size.height * 0.6)) }
        }
        return false
    }

    /// 그림 안내 줄의 자리. 위의 도구 막대와 아래 끝에 걸치지 않을 때만.
    static func place(of marker: String, on screen: Screen) -> CGRect? {
        // 그림 설명과 비슷한 소제목을 잘못 지우지 않게, 안내 말이 함께 보이는 줄만 고릅니다.
        screen.lines.filter { line in
            ["넣기", "넣은뒤", "지우기"].contains(where: line.text.hangul.contains) && line.box.midY > 170 && line.box.midY < screen.size.height - 60 && line.text.squeezed.count >= 8 && Screen.alike(line.text, marker)
        }.max { $0.box.midY < $1.box.midY }?.box
    }

    /// 그림 속 글자가 새로 보이거나, 글자 없는 사진이면 아래 글이 밀려났는지.
    static func landed(_ words: [String], before: Screen, now: Screen, at y: CGFloat) -> Bool {
        if !words.isEmpty {
            // 그림 속 짧은 말("김치찌개")은 본문의 긴 문장에도 들어 있으므로, 길이가 비슷한 줄만 세어 늘었는지 봅니다.
            func count(_ word: String, on screen: Screen) -> Int {
                screen.lines.filter { line in
                    let sizes = [line.text.squeezed.count, word.squeezed.count]
                    return line.text.hangul.count >= 3 && sizes.max()! <= sizes.min()! * 2 && Screen.alike(line.text, word)
                }.count
            }
            return words.contains { count($0, on: now) > count($0, on: before) }
        }
        let below = before.lines.filter { $0.box.minY > y + 10 && $0.text.squeezed.count >= 6 }
        return !below.isEmpty && below.allSatisfy { old in
            !now.lines.contains { Screen.alike($0.text, old.text) && abs($0.box.midY - old.box.midY) < 60 }
        }
    }

    private func fillPublish(_ post: Post, at date: Date) async throws -> CGRect {
        guard date > .now.addingTimeInterval(120) else { throw Halt("예약 시각이 지났거나 너무 가까워요. 새 시각을 고른 뒤 다시 눌러 주세요.") }
        var tag = try await look("발행 창을 찾고 있어요.", tries: 1) { Self.tagInput(on: $0) }
        if tag == nil {
            // 발행 창 안에도 '발행' 버튼이 있습니다. 창이 닫혀 있고 맨 위 오른쪽에 하나만 보일 때만 누릅니다.
            let opener = try await look("발행 창을 찾고 있어요.", tries: 3) { Self.publishOpener(on: $0) }
            guard let opener else { throw Halt("발행 창을 여는 버튼을 찾지 못했어요. 발행 창을 직접 연 뒤 아래 버튼을 눌러 주세요.") }
            try await act("발행 창을 열고 있어요.") { try await self.hand.click(opener.center) }
            tag = try await look("태그 칸을 찾고 있어요.", tries: 3) { Self.tagInput(on: $0) }
        }
        guard let tag else { throw Halt("태그 칸을 찾지 못했어요. 창을 키우거나, 이미 넣은 태그를 지운 뒤 다시 해 주세요.") }

        try await act("태그를 넣고 있어요.") { try await self.hand.click(tag.center) }
        for (i, name) in post.tags.enumerated() {
            let name = name.filter { !$0.isWhitespace && $0 != "#" }
            try await act("태그를 넣고 있어요. (\(i + 1)/\(post.tags.count))") { try await self.hand.paste(name); try await self.hand.pressReturn() }
            if i == 0 {
                let seen = try await look("태그를 확인하고 있어요.") { screen in
                    // 본문 글과 헷갈리지 않게, 태그 칸이 있던 자리에서만 찾습니다.
                    screen.find(name).first { $0.minX > tag.minX - 40 && $0.maxX < tag.minX + 360 && abs($0.midY - tag.midY) < 50 }
                }
                guard seen != nil else { throw Halt("태그가 태그 칸에 들어가지 않은 것 같아 멈췄어요. 본문에 잘못 들어갔는지 봐 주세요.") }
            }
        }
        do {
            return try await reserve(date)
        } catch let halt as Halt {
            throw Halt("태그까지 넣었어요. 예약 시각은 직접 맞춰 주세요. \(halt.message)")
        }
    }

    /// 화면에 이 글의 본문이 한 줄이라도 보이는지. 짧은 줄뿐인 글은 가릴 수 없어 참으로 봅니다.
    static func shows(_ post: Post, on screen: Screen) -> Bool {
        let sentences = post.text.split(separator: "\n").map(String.init).filter { $0.squeezed.count >= 8 }
        return sentences.isEmpty || screen.lines.contains { line in
            line.text.squeezed.count >= 6 && sentences.contains { Screen.alike(line.text, $0) }
        }
    }

    static func emptyBody(on screen: Screen, below y: CGFloat) -> CGRect? {
        Label.body.lazy.flatMap(screen.find).first { $0.minY > y }
    }

    /// 발행 창이 열려 있을 때만, 그 창 안의 태그 칸.
    static func tagInput(on screen: Screen) -> CGRect? {
        guard let now = screen.exact(Label.now).first else { return nil }
        return screen.find(Label.tagInput).first { abs($0.minX - now.minX) < 250 }
    }

    static func publishOpener(on screen: Screen) -> CGRect? {
        guard screen.exact(Label.now).isEmpty, screen.find(Label.tagInput).isEmpty else { return nil }
        var buttons = screen.exact(Label.publish)
        if buttons.isEmpty, let save = screen.exact(Label.save).first {
            // 색 바탕의 작은 글자라 둘째 글자를 잘못 읽기도 합니다. 저장 버튼 바로 옆에 있을 때만 믿습니다.
            let words: [Screen.Piece] = screen.lines.flatMap(\.words)
            for word in words where word.text.count == 2 && word.text.first == Label.publish.first {
                let gap = word.box.minX - save.maxX
                if abs(word.box.midY - save.midY) < 8, gap >= 0, gap < 160 { buttons.append(word.box) }
            }
        }
        guard buttons.count == 1, let button = buttons.first, button.midY < 110, button.midX > screen.size.width * 0.6 else { return nil }
        return button
    }

    // 예약 -------------------------------------------------------------------

    private func reserve(_ date: Date) async throws -> CGRect {
        let want = MonthGrid.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let choice = try await look("예약을 고르고 있어요.") { screen -> CGRect? in
            guard let now = screen.exact(Label.now).first else { return nil }
            return screen.exact(Label.reserve).first { abs($0.midY - now.midY) < 14 && $0.minX > now.minX }
        }
        guard let choice else { throw Halt("예약을 고르는 곳을 찾지 못했어요.") }
        try await act("예약을 고르고 있어요.") { try await self.hand.click(choice.center) }

        guard var row = try await look("예약 날짜를 읽고 있어요.", tries: 3, { Self.schedule(on: $0) }) else { throw Halt("예약 날짜를 읽지 못했어요.") }
        let place = row.box
        if let close = try await look("예약 날짜를 읽고 있어요.", near: place, { Self.schedule(on: $0) }) { row = close }
        if row.day != [want.year!, want.month!, want.day!] {
            try await pickDay(want, from: row)
            guard let changed = try await look("예약 날짜를 확인하고 있어요.", near: place, { Self.schedule(on: $0) }), changed.day == [want.year!, want.month!, want.day!] else {
                throw Halt("날짜가 바뀌었는지 확인하지 못했어요.")
            }
            row = changed
        }
        for turn in 0...3 {
            let time = [want.hour!, want.minute!]
            if row.day == [want.year!, want.month!, want.day!], row.time.map(\.value) == time { return place }
            guard turn < 3 else { break }
            for part in 0...1 where row.time[part].value != time[part] {
                try await act("예약 시각을 맞추고 있어요.") { try await self.hand.choose(String(format: "%02d", time[part]), at: row.time[part].box.center) }
            }
            guard let now = try await look("예약 시각을 확인하고 있어요.", near: place, { Self.schedule(on: $0) }) else { break }
            row = now
        }
        throw Halt("시각이 바뀌었는지 확인하지 못했어요.")
    }

    // 발행 -------------------------------------------------------------------

    /// 되돌리기 어려운 한 번. 멈출 틈을 준 뒤, 화면을 처음부터 다시 읽어 모두 맞을 때만 누르고 다시 누르지 않습니다.
    private func publish(_ post: Post, at date: Date, row: CGRect, _ publishing: @MainActor () -> Void) async throws -> String {
        let want = MonthGrid.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        for left in (1...5).reversed() {
            try await act("\(left)초 뒤에 발행을 눌러요. 멈추려면 Esc를 누르세요.") { try await Task.sleep(for: .seconds(1)) }
        }
        let leave = "모두 넣었지만 발행은 누르지 않았어요. 확인하고 직접 눌러 주세요."
        guard let now = try await look("예약 시각을 다시 확인하고 있어요.", near: row, { Self.schedule(on: $0) }),
              now.day == [want.year!, want.month!, want.day!], now.time.map(\.value) == [want.hour!, want.minute!] else {
            throw Halt("\(leave) 예약 시각이 고른 시각과 같은지 확인하지 못했어요.")
        }
        guard try await look("고른 글이 맞는지 확인하고 있어요.", { Self.shows(post, on: $0) ? true : nil }) != nil else {
            throw Halt("\(leave) 화면의 글이 고른 글인지 확인하지 못했어요.")
        }
        guard let button = try await look("발행 버튼을 찾고 있어요.", { Self.finalButton(on: $0, below: row) }) else {
            throw Halt("\(leave) 예약 안내나 발행 버튼이 보이지 않아요.")
        }
        guard date > .now.addingTimeInterval(60) else { throw Halt("\(leave) 예약 시각이 너무 가까워졌어요. 시각도 뒤로 바꿔 주세요.") }
        try check()
        state = .working("발행을 누르고 있어요.")
        defaults.set(started, forKey: "autoFilled")
        publishing()
        try await hand.click(button.center)
        for _ in 0..<40 {
            if !browser.isWriting { return "발행을 눌렀고 글쓰기 화면이 닫혔어요. 네이버의 예약 글 목록에서 한 번 확인해 주세요." }
            if web.window?.attachedSheet != nil { throw Halt("발행을 눌렀더니 네이버가 안내 창을 띄웠어요. 읽고 골라 주세요.") }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw Halt("발행을 눌렀는데 글쓰기 화면이 그대로예요. 화면의 안내를 읽고, 다시 누르기 전에 네이버의 예약 글 목록에 이 글이 있는지 봐 주세요.")
    }

    /// 예약 안내가 보일 때만, 예약 시각 아래에 하나뿐인 발행 버튼.
    static func finalButton(on screen: Screen, below row: CGRect) -> CGRect? {
        guard !screen.exact(Label.now).isEmpty, screen.lines.contains(where: {
            $0.text.squeezed.count >= 8 && Screen.alike($0.text, Label.reserved) && abs($0.box.midY - row.midY) < 80 && $0.box.maxX > row.minX
        }) else { return nil }
        let buttons = screen.exact(Label.publish).filter { $0.minY > row.maxY && $0.minY < row.maxY + 200 && $0.midX > row.minX }
        return buttons.count == 1 ? buttons[0] : nil
    }

    struct Schedule {
        let day: [Int]
        let box: CGRect
        let time: [(value: Int, box: CGRect)]
    }

    /// "2026. 12. 28" 옆이나 바로 아래에 있는 시와 분.
    static func schedule(on screen: Screen) -> Schedule? {
        // 목록 상자의 화살표가 숫자로 붙어 읽히기도 해서("00⇕" → "008") 시와 분은 앞의 두 글자만 봅니다.
        // 화살표가 따로 떨어져 한 자리 숫자로 읽히면("09 4 00") 두 자리 숫자만 남깁니다.
        func clock(_ pieces: [Screen.Piece]) -> [(value: Int, box: CGRect)] {
            let pairs = pieces.filter { $0.text.count >= 2 }
            return (pairs.count >= 2 ? pairs : pieces).map { (value: Int($0.text.prefix(2)) ?? -1, box: $0.box) }
        }
        for line in screen.lines {
            let day = line.numbers.prefix(3).compactMap { Int($0.text) }
            guard day.count == 3, (2020...2099).contains(day[0]), (1...12).contains(day[1]), (1...31).contains(day[2]) else { continue }
            let box = line.numbers[0].box.union(line.numbers[2].box)
            var rest = Array(line.numbers.dropFirst(3))
            if rest.filter({ $0.text.count >= 2 }).count < 2 {
                let others = screen.lines.filter { $0.box != line.box }.flatMap(\.numbers)
                let beside = others.filter { abs($0.box.midY - box.midY) < 12 && $0.box.minX > box.minX }
                rest = (rest + beside).sorted { $0.box.minX < $1.box.minX }
            }
            let time = clock(rest)
            guard time.count >= 2, (0...23).contains(time[0].value), (0...59).contains(time[1].value) else { continue }
            return Schedule(day: day, box: box, time: Array(time.prefix(2)))
        }
        return nil
    }

    private func pickDay(_ want: DateComponents, from row: Schedule) async throws {
        try await act("예약 날짜를 고르고 있어요.") { try await self.hand.click(row.box.center) }
        var (year, month) = (row.day[0], row.day[1])
        let ahead = (want.year! - year) * 12 + want.month! - month
        guard (0...2).contains(ahead) else { throw Halt("너무 먼 날짜예요.") }
        for turn in 0...ahead {
            guard let page = try await look("달력을 읽고 있어요.", { Self.monthPage(on: $0, year: year, month: month, below: row.box) }) else { throw Halt("달력을 읽지 못했어요.") }
            if turn == ahead { return try await act("예약 날짜를 고르고 있어요.") { try await self.hand.click(page.grid.center(of: want.day!)) } }
            try await act("다음 달로 넘기고 있어요.") { try await self.hand.click(CGPoint(x: page.grid.lastColumnX, y: page.title.midY)) }
            (year, month) = month == 12 ? (year + 1, 1) : (year, month + 1)
        }
    }

    /// 연도와 달이 적힌 제목과 그 아래 날짜들.
    static func monthPage(on screen: Screen, year: Int, month: Int, below field: CGRect) -> (title: CGRect, grid: MonthGrid)? {
        for line in screen.lines where line.numbers.prefix(2).compactMap({ Int($0.text) }) == [year, month] && line.numbers.count == 2 {
            guard abs(line.box.midY - field.midY) > 12 else { continue }
            let days = screen.lines.flatMap(\.numbers).filter {
                $0.box.midY > line.box.maxY && $0.box.midY < line.box.maxY + 320 && abs($0.box.midX - line.box.midX) < 200
            }
            if let grid = MonthGrid(year: year, month: month, numbers: days) { return (line.box, grid) }
        }
        return nil
    }

    // 보기와 누르기 -------------------------------------------------------------

    /// 화면을 읽어 찾는 것이 나올 때까지 몇 번 더 봅니다.
    private func look<T>(_ doing: String, tries: Int = 2, near: CGRect? = nil, _ find: (Screen) throws -> T?) async throws -> T? {
        for turn in 0..<tries {
            if turn > 0 { try await Task.sleep(for: .seconds(1)) }
            try check()
            state = .working(doing)
            let screen = try await Screen.read(web, near: near)
            try check()
            if let found = try find(screen) { return found }
            Self.misses.append("MISS \(doing): " + screen.lines.map { "\($0.text)@\(Int($0.box.midX)),\(Int($0.box.midY))" }.joined(separator: " ; "))
        }
        return nil
    }

    private func act(_ doing: String, _ action: () async throws -> Void) async throws {
        try check()
        state = .working(doing)
        try await action()
        try check()
    }

    private func check() throws {
        try Task.checkCancellation()
        guard browser.isWriting, let window = web.window else { throw Halt("글쓰기 화면에서 벗어나 멈췄어요.") }
        guard window.isKeyWindow, window.attachedSheet == nil else { throw Halt("이 창이 맨 앞에 있지 않아 멈췄어요. 끝날 때까지 다른 창을 누르지 마세요.") }
    }
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
