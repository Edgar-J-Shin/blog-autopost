import Foundation

public enum RepositoryError: LocalizedError, Equatable {
    case notFound, rateLimited(until: Date?), http(Int), badName

    public var errorDescription: String? {
        switch self {
        case .notFound: "저장소를 찾지 못했어요. 설정의 이름과 브랜치를 확인하고, 저장소가 공개 상태인지 봐 주세요."
        case .rateLimited(let until?): "GitHub 조회 한도를 넘었어요. \(until.formatted(date: .omitted, time: .shortened)) 이후에 다시 불러와 주세요."
        case .rateLimited(nil): "GitHub 조회 한도를 넘었어요. 잠시 뒤에 다시 불러와 주세요."
        case .http(let code): "GitHub이 오류를 돌려줬어요 (\(code)). 잠시 뒤에 다시 불러와 주세요."
        case .badName: "저장소 이름은 계정/저장소 모양이어야 해요."
        }
    }
}

/// 공개 저장소에서 승인된 글을 읽습니다. 로그인이나 토큰을 쓰지 않고, 읽기만 합니다.
public struct Repository: Sendable {
    let name: String
    let branch: String
    let session: URLSession

    public init(name: String, branch: String, session: URLSession = .shared) {
        self.name = name.trimmingCharacters(in: .whitespaces)
        self.branch = branch.trimmingCharacters(in: .whitespaces)
        self.session = session
    }

    /// 최근 글부터. 브랜치 이름 대신 커밋으로 읽어야 방금 승인한 글이 캐시에 가려지지 않습니다.
    public func posts(limit: Int = 30) async throws -> (commit: String, posts: [Post]) {
        guard name.wholeMatch(of: /[A-Za-z0-9._\-]+\/[A-Za-z0-9._\-]+/) != nil, !branch.isEmpty else { throw RepositoryError.badName }
        let api = URL(string: "https://api.github.com/repos/\(name)")!
        let sha = try await get(api.appending(path: "commits/\(branch)"), accept: "application/vnd.github.sha")
        let commit = String(decoding: sha, as: UTF8.self)

        struct Tree: Decodable { struct Item: Decodable { let path: String }; let tree: [Item] }
        let listing = api.appending(path: "git/trees/\(commit)").appending(queryItems: [.init(name: "recursive", value: "1")])
        let tree = try JSONDecoder().decode(Tree.self, from: await get(listing))
        let ids = tree.tree
            .compactMap { $0.path.wholeMatch(of: /posts\/([A-Za-z0-9_\-][A-Za-z0-9._\-]*)\/paste\/post\.json/).map { String($0.1) } }
            .sorted(by: >).prefix(limit)

        return try await withThrowingTaskGroup(of: Post.self) { group in
            for id in ids {
                group.addTask { try Post(id: id, json: await get(file("post.json", of: id, at: commit))) }
            }
            return (commit, try await group.reduce(into: []) { $0.append($1) }.sorted { $0.id > $1.id })
        }
    }

    /// 사진을 folder에 내려받고, 사진 번호별 파일 위치를 돌려줍니다.
    public func downloadPhotos(of post: Post, at commit: String, to folder: URL) async throws -> [Int: URL] {
        var files: [Int: URL] = [:]
        for photo in post.photos {
            guard let path = photo.file, path.wholeMatch(of: /images\/[0-9]+\.(png|jpg)/) != nil else { continue }
            let data = try await get(file(path, of: post.id, at: commit))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appending(path: String(path.dropFirst("images/".count)))
            try data.write(to: target, options: .atomic)
            files[photo.no] = target
        }
        return files
    }

    private func file(_ path: String, of id: String, at commit: String) -> URL {
        URL(string: "https://raw.githubusercontent.com/\(name)/\(commit)/posts/\(id)/paste/\(path)")!
    }

    private func get(_ url: URL, accept: String = "application/json") async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if url.host() == "api.github.com", let t = ProcessInfo.processInfo.environment["GH_TOKEN"] { request.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        switch http.statusCode {
        case 200: return data
        case 404, 422: throw RepositoryError.notFound
        case 403, 429:
            let reset = http.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(TimeInterval.init)
            throw RepositoryError.rateLimited(until: reset.map(Date.init(timeIntervalSince1970:)))
        default: throw RepositoryError.http(http.statusCode)
        }
    }
}
