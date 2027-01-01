import AppKit
import WebKit

/// 웹뷰를 사람처럼 누르고 붙여 넣습니다. 앱의 창에 보통의 마우스·키보드 이벤트를 보낼 뿐, 페이지에 코드를 넣지 않습니다.
@MainActor
struct Hand {
    let web: WKWebView

    /// 웹뷰의 왼쪽 위에서 잰 위치를 한 번 누릅니다.
    func click(_ point: CGPoint, times: Int = 1) async throws {
        guard let window = web.window, web.bounds.contains(point) else { throw AutoFill.Halt("누를 곳이 화면 밖에 있어요. 창을 키운 뒤 다시 해 주세요.") }
        let place = web.convert(CGPoint(x: point.x, y: web.isFlipped ? point.y : web.bounds.height - point.y), to: nil)
        func event(_ type: NSEvent.EventType, _ count: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!
        }
        web.mouseMoved(with: event(.mouseMoved))
        try await Task.sleep(for: .milliseconds(150))
        for count in 1...times {
            window.sendEvent(event(.leftMouseDown, count))
            try await Task.sleep(for: .milliseconds(times > 1 ? 40 : 90))
            window.sendEvent(event(.leftMouseUp, count))
            if count < times { try await Task.sleep(for: .milliseconds(60)) }
        }
        try await Task.sleep(for: .milliseconds(400))
    }

    func paste(_ text: String, html: String? = nil) async throws {
        guard Clipboard.copy(text: text, html: html) else { throw AutoFill.Halt("클립보드에 복사하지 못했어요.") }
        try await pasteClipboard()
    }

    func paste(image file: URL) async throws {
        guard Clipboard.copy(image: file) else { throw AutoFill.Halt("그림을 클립보드에 복사하지 못했어요.") }
        try await pasteClipboard()
    }

    private func pasteClipboard() async throws {
        guard let window = web.window else { return }
        if !((window.firstResponder as? NSView)?.isDescendant(of: web) ?? false) { window.makeFirstResponder(web) }
        web.perform(#selector(NSText.paste(_:)), with: nil)
        try await Task.sleep(for: .seconds(1))
    }

    func pressReturn() async throws { try await type("\r") }
    func pressDelete() async throws { try await type("\u{7F}") }

    /// 그 위치에서 휠을 굴립니다. 양수면 아래쪽이 보입니다.
    func scroll(by distance: CGFloat, at point: CGPoint) async throws {
        guard web.window != nil, let screen = NSScreen.screens.first else { return }
        let place = web.convert(CGPoint(x: point.x, y: web.isFlipped ? point.y : web.bounds.height - point.y), to: nil)
        guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(-distance), wheel2: 0, wheel3: 0) else { return }
        // 창에 묶이지 않은 이벤트는 화면 좌표를 창 좌표로 읽으므로, 그렇게 읽었을 때 맞는 자리를 적습니다.
        wheel.location = CGPoint(x: place.x, y: screen.frame.height - place.y)
        if let event = NSEvent(cgEvent: wheel) { web.scrollWheel(with: event) }
        try await Task.sleep(for: .milliseconds(500))
    }

    /// 지금 고른 칸에 글자를 하나씩 칩니다.
    private func type(_ text: String) async throws {
        guard let window = web.window else { return }
        for letter in text {
            for type in [NSEvent.EventType.keyDown, .keyUp] { window.sendEvent(Self.key(letter, type, in: window)) }
            try await Task.sleep(for: .milliseconds(80))
        }
        try await Task.sleep(for: .milliseconds(400))
    }

    /// 목록 상자에서 고릅니다. 눌러서 열린 목록은 Esc로 닫고, 선택된 상자에 항목의 글자를 칩니다.
    func choose(_ item: String, at point: CGPoint) async throws {
        guard let window = web.window else { return }
        let opened = Flag()
        let watch = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { opened.value = true }
        }
        defer { NotificationCenter.default.removeObserver(watch) }
        try await click(point)
        for _ in 0..<20 where !opened.value { try await Task.sleep(for: .milliseconds(100)) }
        guard opened.value else { throw AutoFill.Halt("시각 목록이 열리지 않았어요.") }
        // 목록이 열린 동안에는 목록이 앱의 이벤트를 가져갑니다.
        NSApp.postEvent(Self.key("\u{1B}", .keyDown, in: window), atStart: false)
        try await Task.sleep(for: .milliseconds(700))
        try await type(item)
    }

    private final class Flag { var value = false }
    private static let codes: [Character: UInt16] = ["\r": 36, "\u{7F}": 51, "\u{1B}": 53, "0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25]

    private static func key(_ letter: Character, _ type: NSEvent.EventType, in window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: window.windowNumber, context: nil, characters: String(letter), charactersIgnoringModifiers: String(letter),
                         isARepeat: false, keyCode: codes[letter] ?? 0)!
    }
}
