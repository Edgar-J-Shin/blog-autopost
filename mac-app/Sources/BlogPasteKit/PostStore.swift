import Foundation

/// 글 목록과 고른 글, 올렸다고 표시한 글.
@MainActor
public final class PostStore: ObservableObject {
    @Published public private(set) var posts: [Post] = []
    @Published public private(set) var isLoading = false
    @Published public private(set) var error: String?
    @Published public private(set) var photoFiles: [Int: URL] = [:]
    @Published public private(set) var photoError: String?
    @Published public private(set) var posted: Set<String>
    @Published public var selectedID: String? {
        didSet { if selectedID != oldValue { loadPhotos() } }
    }

    public var selected: Post? { posts.first { $0.id == selectedID } }
    public var photoFolder: URL? { photoFiles.values.first?.deletingLastPathComponent() }

    private let defaults: UserDefaults
    private let session: URLSession
    private let cache: URL
    private var commit = ""
    private var repository: Repository?
    private var lastLoad = Date.distantPast
    private var photoTask: Task<Void, Never>?

    public init(defaults: UserDefaults = .standard, session: URLSession = .shared,
                cache: URL = .cachesDirectory.appending(path: "BlogPaste")) {
        defaults.register(defaults: SettingKey.defaults)
        self.defaults = defaults
        self.session = session
        self.cache = cache
        posted = Set(defaults.stringArray(forKey: "posted") ?? [])
    }

    public func reload() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let source = Repository(name: defaults.string(forKey: SettingKey.repository) ?? "",
                                branch: defaults.string(forKey: SettingKey.branch) ?? "", session: session)
        do {
            let before = selected
            (commit, posts) = try await source.posts()
            repository = source
            error = nil
            lastLoad = .now
            // 고른 글을 이미 올렸으면 아직 올리지 않은 최근 글로 넘어갑니다.
            if selected == nil || posted.contains(selectedID ?? "") && posts.contains(where: { !posted.contains($0.id) }) {
                selectedID = (posts.first { !posted.contains($0.id) } ?? posts.first)?.id
            } else if selected != before {
                loadPhotos()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// 앱으로 돌아왔을 때 새로 승인한 글이 보이게 합니다. GitHub 조회 한도(한 시간 60번)를 아끼려고 5분은 기다립니다.
    public func reloadIfStale() async {
        if Date.now.timeIntervalSince(lastLoad) > 300 { await reload() }
    }

    public func setPosted(_ value: Bool, id: String) {
        if value { posted.insert(id) } else { posted.remove(id) }
        defaults.set(posted.sorted(), forKey: "posted")
    }

    private func loadPhotos() {
        photoTask?.cancel()
        photoFiles = [:]
        photoError = nil
        guard let post = selected, let repository, post.photos.contains(where: { $0.file != nil }) else { return }
        let commit = commit, folder = cache.appending(path: post.id)
        photoTask = Task {
            do {
                let files = try await repository.downloadPhotos(of: post, at: commit, to: folder)
                if !Task.isCancelled { photoFiles = files }
            } catch {
                if !Task.isCancelled { photoError = "사진을 내려받지 못했어요. \(error.localizedDescription)" }
            }
        }
    }
}
