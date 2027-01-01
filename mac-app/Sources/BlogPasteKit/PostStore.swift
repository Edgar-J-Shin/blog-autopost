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
    private let drafts: URL      // 주제로 만든 글. 저장소의 paste/와 같은 모양으로 이 맥에만 둡니다
    private var commit = ""
    private var repository: Repository?
    private var lastLoad = Date.distantPast
    private var photoTask: Task<Void, Never>?

    public init(defaults: UserDefaults = .standard, session: URLSession = .shared,
                cache: URL = .cachesDirectory.appending(path: "BlogPaste"),
                drafts: URL = .applicationSupportDirectory.appending(path: "BlogPaste/posts")) {
        defaults.register(defaults: SettingKey.defaults)
        self.defaults = defaults
        self.session = session
        self.cache = cache
        self.drafts = drafts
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
            let remote = try await source.posts()
            commit = remote.commit
            posts = (remote.posts + localPosts()).sorted { $0.id > $1.id }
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
            if posts.isEmpty { posts = localPosts() }
        }
    }

    /// 만든 글을 이 맥에 저장하고 고릅니다.
    func add(_ article: Article, now: Date = .now) throws -> Post {
        let time = now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)", timeZone: MonthGrid.calendar.timeZone, calendar: MonthGrid.calendar))
        let id = "\(time)-topic", folder = drafts.appending(path: id), images = folder.appending(path: "images")
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        for picture in article.pictures { try picture.data.write(to: images.appending(path: picture.name), options: .atomic) }
        try article.json.write(to: folder.appending(path: "post.json"), options: .atomic)
        let post = try Post(id: id, json: article.json)
        posts.insert(post, at: 0)
        selectedID = id
        return post
    }

    private func localPosts() -> [Post] {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: drafts.path(percentEncoded: false))) ?? []
        return ids.compactMap { id in
            (try? Data(contentsOf: drafts.appending(path: "\(id)/post.json"))).flatMap { try? Post(id: id, json: $0) }
        }.sorted { $0.id > $1.id }
    }

    public func isLocal(_ id: String) -> Bool { id.hasSuffix("-topic") }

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
        if let post = selected, isLocal(post.id) {
            for photo in post.photos {
                let file = drafts.appending(path: "\(post.id)/images/\(String(format: "%02d", photo.no)).png")
                if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) { photoFiles[photo.no] = file }
            }
            return
        }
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
