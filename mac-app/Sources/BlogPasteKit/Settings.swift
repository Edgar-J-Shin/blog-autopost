import SwiftUI

public enum SettingKey {
    public static let repository = "repository", branch = "branch", blogID = "blogID", automatic = "automatic"
    public static let defaults: [String: Any] = [
        repository: "Edgar-J-Shin/blog-autopost", branch: "main", blogID: "sjh1253", automatic: true,
    ]
}

/// 네이버 글쓰기 화면 주소. 아이디로 쓸 수 없는 글자가 있으면 블로그 첫 화면으로 갑니다.
public func writePageURL(blogID: String) -> URL {
    let id = blogID.trimmingCharacters(in: .whitespaces)
    guard id.wholeMatch(of: /[A-Za-z0-9_\-]+/) != nil else { return URL(string: "https://blog.naver.com/")! }
    return URL(string: "https://blog.naver.com/\(id)/postwrite")!
}

public struct SettingsView: View {
    @AppStorage(SettingKey.repository) private var repository = ""
    @AppStorage(SettingKey.branch) private var branch = ""
    @AppStorage(SettingKey.blogID) private var blogID = ""

    public init() {}

    public var body: some View {
        Form {
            TextField("GitHub 저장소", text: $repository, prompt: Text("계정/저장소"))
            TextField("브랜치", text: $branch)
            TextField("네이버 블로그 아이디", text: $blogID)
            Text("바꾼 값은 글 목록을 다시 불러오거나 글쓰기를 다시 열 때 적용돼요.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 420)
    }
}
