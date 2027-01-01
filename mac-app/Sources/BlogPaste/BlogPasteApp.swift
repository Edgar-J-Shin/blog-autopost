import BlogPasteKit
import SwiftUI

@main
struct BlogPasteApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("블로그 붙여넣기", id: "main") {
            MainView(browser: delegate.browser, store: delegate.store, guide: delegate.guide, filler: delegate.filler, writer: delegate.writer)
        }
        .defaultSize(width: 1360, height: 880)
        Settings { SettingsView() }
    }
}

/// 창을 닫아도 쓰던 글이 남도록 웹뷰를 앱이 들고 있습니다.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = PostStore()
    let browser = Browser()
    let guide = PasteGuide()
    private(set) lazy var filler = AutoFill(browser: browser)
    private(set) lazy var writer = TopicWriter(store: store, filler: filler)

    func applicationDidFinishLaunching(_ n: Notification) {
        if ProcessInfo.processInfo.arguments.contains("--fixture") { Task { try? await Task.sleep(for: .seconds(4)); await probe() } }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard browser.isWriting else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "앱을 끝낼까요?"
        alert.informativeText = "글쓰기 화면이 열려 있어요. 저장하지 않은 글은 사라질 수 있어요."
        alert.addButton(withTitle: "끝내기")
        alert.addButton(withTitle: "취소")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }
}
