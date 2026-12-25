import AppKit
import Combine
import WebKit

/// 네이버 화면을 보여 주는 웹뷰와, 그 화면이 여는 새 창.
///
/// 이 앱은 페이지에 스크립트를 넣거나 클릭·입력을 대신하지 않습니다. 로그인, 붙여넣기, 발행은 사람이 합니다.
@MainActor
public final class Browser: NSObject, ObservableObject {
    public let webView: WKWebView
    @Published public private(set) var url: URL?
    @Published public private(set) var isLoading = false
    @Published public private(set) var canGoBack = false
    @Published public private(set) var error: String?
    /// 글쓰기 화면이 열려 있는지. 로그인 전에는 이 화면이 잠깐 열렸다가 로그인으로 넘어가므로, 조금 머문 뒤에 참이 됩니다.
    @Published public private(set) var isWriting = false
    /// 사진 올리기 창이 처음 열 폴더.
    public var photoFolder: URL?
    /// 사람이 글쓰기 화면에서 붙여넣기 명령을 내렸을 때.
    public var onPaste: () -> Void = {}

    private(set) var popups: [NSWindow] = []
    private var titles: [NSWindow: AnyCancellable] = [:]
    private let settle: Duration
    private var arrival: Task<Void, Never>?
    private var pasteCommand: AnyCancellable?
    private var leftWritePage: AnyCancellable?

    public init(dataStore: WKWebsiteDataStore? = nil, settle: Duration = .seconds(2)) {
        self.settle = settle
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore ?? .default()      // 기본 저장소라 쿠키가 앱을 꺼도 남습니다
        configuration.applicationNameForUserAgent = Self.userAgentSuffix
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.uiDelegate = self
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = false      // 스크롤하다 쓰던 글에서 벗어나지 않게
        webView.publisher(for: \.url).assign(to: &$url)
        leftWritePage = webView.publisher(for: \.url).sink { [weak self] url in
            if !Self.isWritePage(url) { self?.left() }
        }
        webView.publisher(for: \.isLoading).assign(to: &$isLoading)
        webView.publisher(for: \.canGoBack).assign(to: &$canGoBack)
        // ⌘V도 편집 메뉴를 거칩니다. 페이지를 들여다보지 않고 앱의 메뉴 명령만 봅니다.
        pasteCommand = NotificationCenter.default.publisher(for: NSMenu.didSendActionNotification).sink { [weak self] note in
            let action = (note.userInfo?["MenuItem"] as? NSMenuItem)?.action
            MainActor.assumeIsolated { self?.menuDidSend(action) }
        }
    }

    /// 웹뷰의 기본 이름에는 Safari 버전이 없어 오래된 브라우저로 여기는 사이트가 있습니다. 앱 이름도 함께 밝힙니다.
    static var userAgentSuffix: String {
        let system = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        return "Version/\(system < 26 ? system + 3 : system).0 Safari/605.1.15 BlogPaste/1.0"
    }

    private func menuDidSend(_ action: Selector?) {
        guard action == #selector(NSText.paste(_:)) || action == #selector(NSTextView.pasteAsPlainText(_:)),
              isWriting, let window = webView.window, window.isKeyWindow,
              let focused = window.firstResponder as? NSView, focused.isDescendant(of: webView) else { return }
        onPaste()
    }

    private func left() {
        arrival?.cancel()
        isWriting = false
    }

    private static func isWritePage(_ url: URL?) -> Bool {
        let path = url?.path().lowercased() ?? ""
        return url?.host() == "blog.naver.com" && (path.contains("postwrite") || path.contains("postupdate"))
    }

    public func open(_ url: URL) { leave("글쓰기 화면을 새로 열까요?") { self.webView.load(URLRequest(url: url)) } }
    public func goBack() { leave("이전 화면으로 갈까요?") { self.webView.goBack() } }
    public func reload() {
        leave("화면을 새로고침할까요?") {
            if self.webView.url == nil, let url = self.failedURL { self.webView.load(URLRequest(url: url)) } else { self.webView.reload() }
        }
    }
    private var failedURL: URL?

    private func leave(_ question: String, then go: @escaping () -> Void) {
        guard isWriting, let window = webView.window else { return go() }
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = "저장하지 않은 글은 사라질 수 있어요."
        alert.addButton(withTitle: "계속")
        alert.addButton(withTitle: "취소")
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { go() } }
    }
}

extension Browser: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        // 웹 주소만 엽니다. 다른 앱을 부르는 주소는 무시합니다.
        ["https", "http", "about", "blob", "data"].contains(action.request.url?.scheme?.lowercased() ?? "") ? .allow : .cancel
    }

    public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if webView === self.webView { error = nil }
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if webView === self.webView { left() }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView, Self.isWritePage(webView.url) else { return }
        arrival?.cancel()
        arrival = Task {
            try? await Task.sleep(for: settle)
            if !Task.isCancelled { isWriting = true }
        }
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let error = error as NSError
        // 다른 주소로 넘어가며 취소된 것은 오류가 아닙니다.
        guard webView === self.webView, error.code != NSURLErrorCancelled, error.domain != "WebKitErrorDomain" else { return }
        failedURL = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL
        self.error = "페이지를 열지 못했어요. \(error.localizedDescription)"
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === self.webView { error = "페이지가 멈췄어요. 새로고침해 주세요." }
    }
}

extension Browser: WKUIDelegate {
    public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                        for action: WKNavigationAction, windowFeatures features: WKWindowFeatures) -> WKWebView? {
        let size = NSSize(width: max(features.width?.doubleValue ?? 900, 360), height: max(features.height?.doubleValue ?? 700, 300))
        let popup = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
        popup.uiDelegate = self
        popup.navigationDelegate = self
        let window = NSWindow(contentRect: popup.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = popup
        window.delegate = self
        // 주소창이 없으니 어느 사이트인지 창 제목에 보여 줍니다.
        titles[window] = popup.publisher(for: \.title).combineLatest(popup.publisher(for: \.url)).sink { [weak window] title, url in
            window?.title = [url?.host(), title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        popups.append(window)
        return popup
    }

    public func webViewDidClose(_ webView: WKWebView) {
        if webView !== self.webView { webView.window?.close() }
    }

    public func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                        initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        if let photoFolder { panel.directoryURL = photoFolder }
        let answer = if let window = webView.window { await panel.beginSheetModal(for: window) } else { panel.runModal() }
        return answer == .OK ? panel.urls : nil
    }

    public func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                        initiatedByFrame frame: WKFrameInfo) async {
        _ = await ask(message, frame, on: webView, buttons: ["확인"])
    }

    public func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                        initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await ask(message, frame, on: webView, buttons: ["확인", "취소"])
    }

    public func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                        initiatedByFrame frame: WKFrameInfo) async -> String? {
        let field = NSTextField(string: defaultText ?? "")
        field.frame.size = NSSize(width: 260, height: 24)
        return await ask(prompt, frame, on: webView, buttons: ["확인", "취소"], field: field) ? field.stringValue : nil
    }

    private func ask(_ message: String, _ frame: WKFrameInfo, on webView: WKWebView, buttons: [String],
                     field: NSTextField? = nil) async -> Bool {
        let alert = NSAlert()
        alert.messageText = "\(frame.securityOrigin.host)의 메시지"
        alert.informativeText = message
        alert.accessoryView = field
        buttons.forEach { alert.addButton(withTitle: $0) }
        let answer = if let window = webView.window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
        return answer == .alertFirstButtonReturn
    }
}

extension Browser: NSWindowDelegate {
    public func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        titles[window] = nil
        popups.removeAll { $0 === window }
    }
}
