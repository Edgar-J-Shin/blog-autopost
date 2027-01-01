import SwiftUI

public enum SettingKey {
    public static let repository = "repository", branch = "branch", blogID = "blogID", automatic = "automatic", model = "model"
    public static let defaults: [String: Any] = [
        repository: "Edgar-J-Shin/blog-autopost", branch: "main", blogID: "sjh1253", automatic: true, model: "claude-sonnet-5-5",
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
    @AppStorage(SettingKey.model) private var model = ""
    @State private var key = ""
    @State private var keyState = APIKey.exists ? "저장돼 있어요." : "아직 없어요."

    public init() {}

    public var body: some View {
        Form {
            TextField("GitHub 저장소", text: $repository, prompt: Text("계정/저장소"))
            TextField("브랜치", text: $branch)
            TextField("네이버 블로그 아이디", text: $blogID)
            Text("바꾼 값은 글 목록을 다시 불러오거나 글쓰기를 다시 열 때 적용돼요.")
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            SecureField("Claude API 키", text: $key, prompt: Text("sk-ant-…"))
            HStack {
                Button("키 저장") { keyState = APIKey.save(key) ? "저장했어요." : "키체인에 저장하지 못했어요."; key = "" }.disabled(key.isEmpty)
                Button("키 지우기") { APIKey.save(""); keyState = "지웠어요." }
                Text(keyState).foregroundStyle(.secondary)
            }
            TextField("Claude 모델", text: $model)
            Text("주제로 글 쓰기에만 써요. 키는 이 맥의 키체인에만 저장되고, 쓴 만큼 Claude Console 계정에서 요금이 나가요.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 420)
    }
}
