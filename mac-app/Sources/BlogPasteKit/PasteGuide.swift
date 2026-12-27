import AppKit

/// 사람이 ⌘V로 붙여 넣을 때마다 클립보드를 다음 항목으로 바꿉니다: 제목 → 본문 → 태그.
///
/// 클립보드만 다루고 웹 화면은 건드리지 않습니다. 앱이 대신 채우는 일은 AutoFill이 합니다.
@MainActor
public final class PasteGuide: ObservableObject {
    public enum Step: CaseIterable, Sendable { case title, body, tags }

    /// 지금 클립보드에 있는 항목.
    @Published public private(set) var step: Step?
    @Published public private(set) var isFinished = false
    @Published public var isAutomatic: Bool {
        didSet { defaults.set(isAutomatic, forKey: SettingKey.automatic) }
    }

    private let defaults: UserDefaults
    private let pasteboard: NSPasteboard
    private let delay: Duration
    private var post: Post?
    private var changeCount = -1
    private var advance: Task<Void, Never>?

    /// 붙여넣기는 웹뷰의 다른 프로세스에서 일어나 끝난 때를 알 수 없으므로, 다 읽어 갈 만큼 기다렸다가 바꿉니다.
    public init(defaults: UserDefaults = .standard, pasteboard: NSPasteboard = .general, delay: Duration = .seconds(1)) {
        defaults.register(defaults: SettingKey.defaults)
        self.defaults = defaults
        self.pasteboard = pasteboard
        self.delay = delay
        isAutomatic = defaults.bool(forKey: SettingKey.automatic)
    }

    public func copy(_ step: Step, of post: Post) {
        advance?.cancel()
        advance = nil
        let done = switch step {
        case .title: Clipboard.copy(text: post.title, to: pasteboard)
        case .body: Clipboard.copy(text: post.text, html: post.html, to: pasteboard)
        case .tags: Clipboard.copy(text: post.tagLine, to: pasteboard)
        }
        self.post = post
        self.step = done ? step : nil
        isFinished = false
        changeCount = pasteboard.changeCount
    }

    /// 글쓰기 화면에 들어왔을 때. 자동이 꺼져 있으면 클립보드를 건드리지 않습니다.
    public func begin(_ post: Post) {
        if isAutomatic { copy(.title, of: post) }
    }

    /// 자동 채우기가 클립보드를 쓰는 동안 순서를 놓습니다.
    public func pause() {
        advance?.cancel()
        advance = nil
        step = nil
        isFinished = false
    }

    /// 사람이 글쓰기 화면에 붙여 넣었을 때.
    public func pasted() {
        guard isAutomatic, advance == nil, let step, let post, holdsOurCopy else { return }
        advance = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            advance = nil
            guard holdsOurCopy else { return }      // 그사이 다른 것을 복사했다면 덮어쓰지 않습니다
            if let next = Step.allCases.drop(while: { $0 != step }).dropFirst().first {
                copy(next, of: post)
            } else {
                self.step = nil
                isFinished = true
            }
        }
    }

    private var holdsOurCopy: Bool { pasteboard.changeCount == changeCount }
}
