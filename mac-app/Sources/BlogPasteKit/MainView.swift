import SwiftUI
import WebKit

public struct MainView: View {
    @ObservedObject var browser: Browser
    @ObservedObject var store: PostStore
    @ObservedObject var guide: PasteGuide
    let filler: AutoFill
    let writer: TopicWriter
    @AppStorage(SettingKey.blogID) private var blogID = ""

    public init(browser: Browser, store: PostStore, guide: PasteGuide, filler: AutoFill, writer: TopicWriter) {
        self.browser = browser
        self.store = store
        self.guide = guide
        self.filler = filler
        self.writer = writer
    }

    public var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                toolbar
                Divider()
                if let error = browser.error {
                    Text(error).padding(8).frame(maxWidth: .infinity).background(.orange.opacity(0.2))
                }
                WebViewHost(webView: browser.webView)
            }
            .frame(minWidth: 640, maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
            PostPanel(store: store, guide: guide, filler: filler, writer: writer, canFill: browser.isWriting)
                .frame(minWidth: 280, idealWidth: 330, maxWidth: 460, maxHeight: .infinity)
        }
        .task {
            if browser.url == nil { browser.open(writePageURL(blogID: blogID)) }
            // 새로 승인한 글이 저절로 나오게 합니다.
            while !Task.isCancelled {
                await store.reload()
                try? await Task.sleep(for: .seconds(600))
            }
        }
        .onAppear { browser.onPaste = { guide.pasted() } }
        .onChange(of: browser.isWriting) { begin() }
        .onChange(of: store.selectedID) { begin() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await store.reloadIfStale() }
        }
        .onChange(of: store.photoFiles) { browser.photoFolder = store.photoFolder }
    }

    /// 글쓰기 화면이 열려 있고 아직 올리지 않은 글이면 제목부터 클립보드에 올립니다.
    private func begin() {
        if browser.isWriting, let post = store.selected, !store.posted.contains(post.id) { guide.begin(post) }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Button { browser.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(!browser.canGoBack).help("이전 화면")
            Button { browser.reload() } label: { Image(systemName: "arrow.clockwise") }.help("새로고침")
            // 비밀번호를 넣기 전에 어느 사이트인지 볼 수 있어야 합니다.
            Label(browser.url?.host() ?? "", systemImage: browser.url?.scheme == "https" ? "lock.fill" : "lock.open")
                .foregroundStyle(.secondary).lineLimit(1)
            if browser.isLoading { ProgressView().controlSize(.small) }
            Spacer()
            Button("글쓰기 열기") { browser.open(writePageURL(blogID: blogID)) }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

private struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
