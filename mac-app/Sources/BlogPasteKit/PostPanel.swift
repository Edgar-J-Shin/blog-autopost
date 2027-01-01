import SwiftUI

struct PostPanel: View {
    @ObservedObject var store: PostStore
    @ObservedObject var guide: PasteGuide
    let filler: AutoFill
    let writer: TopicWriter
    let canFill: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TopicBox(writer: writer).padding(12)
            Divider()
            HStack {
                Picker("글", selection: $store.selectedID) {
                    ForEach(store.posts) { post in
                        Text((store.posted.contains(post.id) ? "✓ " : "") + post.title).tag(Optional(post.id))
                    }
                }
                .labelsHidden()
                .disabled(store.posts.isEmpty)
                if store.isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Button { Task { await store.reload() } } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).help("승인한 글 다시 불러오기")
                }
            }
            .padding(12)
            Divider()
            if let error = store.error { Notice(text: error).padding(12) }
            if let post = store.selected {
                PostSteps(post: post, store: store, guide: guide, filler: filler, canFill: canFill).id(post.id)
            } else {
                Text(store.isLoading ? "글을 불러오는 중이에요." : store.error == nil ? "글이 아직 없어요. 위에 주제를 적거나, 초안 PR을 머지하면 여기에 나와요." : "")
                    .foregroundStyle(.secondary).padding(12)
                Spacer()
            }
        }
    }
}

private struct PostSteps: View {
    let post: Post
    @ObservedObject var store: PostStore
    @ObservedObject var guide: PasteGuide
    @ObservedObject var filler: AutoFill
    let canFill: Bool
    @State private var copiedTag: String?
    @AppStorage("publishToo") private var publishToo = true
    @State private var chosen: Date?
    @State private var now = Date.now

    init(post: Post, store: PostStore, guide: PasteGuide, filler: AutoFill, canFill: Bool) {
        self.post = post
        self.store = store
        self.guide = guide
        self.filler = filler
        self.canFill = canFill
    }

    /// 고르지 않으면 시간이 흐르는 대로 따라가 늘 10분쯤 뒤입니다.
    private var publishAt: Date { chosen ?? Post.soon(now: now) }

    private func part(_ part: Calendar.Component) -> Binding<Int> {
        Binding { MonthGrid.calendar.component(part, from: publishAt) } set: { chosen = Post.change(publishAt, part, to: $0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !post.warnings.isEmpty { Notice(text: post.warnings.map { "• \($0)" }.joined(separator: "\n")) }
                autoFill
                VStack(alignment: .leading, spacing: 6) {
                    Text(nowText).font(.headline)
                    Toggle("붙여 넣으면 다음 항목 자동 복사", isOn: $guide.isAutomatic)
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(.green.opacity(0.15), in: .rect(cornerRadius: 6))
                step("1. 제목") {
                    Text(post.title).textSelection(.enabled)
                    copyButton("제목 복사", .title, key: "1")
                }
                step("2. 본문") {
                    copyButton("본문 복사", .body, key: "2")
                    DisclosureGroup("본문 보기") {
                        Text(post.text).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if !post.photos.isEmpty { step("3. 사진") { photos } }
                step(post.photos.isEmpty ? "3. 태그" : "4. 태그") {
                    copyButton("태그 모두 복사", .tags, key: "3")
                    Text("한꺼번에 들어가지 않으면 하나씩 눌러 복사하세요.").font(.callout).foregroundStyle(.secondary)
                    ForEach(post.tags, id: \.self) { tag in
                        Button(copiedTag == tag ? "✓ \(tag)" : "#\(tag)") { copiedTag = Clipboard.copy(text: tag) ? tag : nil }.buttonStyle(.link)
                    }
                }
                step(post.photos.isEmpty ? "4. 예약 발행" : "5. 예약 발행") {
                    Text(Post.text(publishAt)).font(.title3).bold().textSelection(.enabled)
                    Text("위에서 고른 시각이에요. 직접 넣을 때는 발행에서 예약을 고르고 이 시각으로 맞추세요. 한국 시간이에요.")
                        .font(.callout).foregroundStyle(.secondary)
                    Toggle("올렸어요", isOn: Binding { store.posted.contains(post.id) } set: { store.setPosted($0, id: post.id) })
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            while !Task.isCancelled {
                now = .now
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private var autoFill: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("자동으로 채우기").font(.headline)
            Group {
                DatePicker("예약", selection: Binding { publishAt } set: { chosen = $0 }, displayedComponents: .date)
                    .environment(\.timeZone, MonthGrid.calendar.timeZone)
                    .environment(\.locale, Locale(identifier: "ko_KR"))
                HStack(spacing: 4) {
                    Picker("시", selection: part(.hour)) { ForEach(0..<24, id: \.self) { Text(String(format: "%02d시", $0)).tag($0) } }
                    Picker("분", selection: part(.minute)) { ForEach([0, 10, 20, 30, 40, 50], id: \.self) { Text(String(format: "%02d분", $0)).tag($0) } }
                }
                .labelsHidden().fixedSize()
                if chosen == nil {
                    Text("지금부터 10분쯤 뒤예요. 눌러서 고칠 수 있어요.").font(.callout).foregroundStyle(.secondary)
                } else {
                    Button("10분 뒤로 되돌리기") { chosen = nil; now = .now }.buttonStyle(.link)
                }
            }
            .disabled(filler.isWorking)
            if filler.isWorking {
                HStack {
                    ProgressView().controlSize(.small)
                    Button("멈추기") { filler.stop() }.keyboardShortcut(.cancelAction)
                }
            } else {
                Toggle("발행 버튼까지 누르기", isOn: $publishToo)
                Group {
                    Button(publishToo ? "제목부터 발행까지 하기" : "제목부터 예약까지 채우기") {
                        guide.pause(); filler.fillAll(post, at: chosen ?? Post.soon(), pictures: store.photoFiles, publishing: publishing)
                    }.buttonStyle(.borderedProminent)
                    Button(publishToo ? "태그부터 발행까지 하기" : "태그와 예약만 넣기") {
                        guide.pause(); filler.fillTagsAndTime(post, at: chosen ?? Post.soon(), publishing: publishing)
                    }
                }
                .disabled(!canFill || alreadyPosted)
            }
            Text(fillText).font(.callout).textSelection(.enabled)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.blue.opacity(0.1), in: .rect(cornerRadius: 6))
    }

    /// 누르기 바로 전에 '올렸어요'를 켜서, 결과가 애매해도 같은 글을 두 번 발행하지 않게 합니다.
    private var publishing: (@MainActor () -> Void)? {
        guard publishToo else { return nil }
        return { store.setPosted(true, id: post.id) }
    }
    private var alreadyPosted: Bool { publishToo && store.posted.contains(post.id) }

    private var fillText: String {
        switch filler.state {
        case .idle where alreadyPosted: "올렸다고 표시한 글이에요. 다시 올리려면 맨 아래 '올렸어요'를 끄세요."
        case .idle: canFill ? (publishToo ? "새 글쓰기 화면에서 누르세요. 예약을 확인한 뒤 발행까지 눌러요." : "새 글쓰기 화면에서 누르세요. 발행 버튼은 누르지 않아요.") : "로그인해서 글쓰기 화면이 열리면 쓸 수 있어요."
        case .working(let text), .stopped(let text), .done(let text): text
        }
    }

    private var photos: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("본문의 사진 표시 줄에 같은 번호 사진을 끌어다 놓고, 그 줄은 지우세요.").font(.callout).foregroundStyle(.secondary)
            if let error = store.photoError { Notice(text: error) }
            ForEach(post.photos, id: \.no) { photo in
                VStack(alignment: .leading, spacing: 4) {
                    if let file = store.photoFiles[photo.no], let image = NSImage(contentsOf: file) {
                        Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 140)
                            .onDrag { NSItemProvider(contentsOf: file) ?? NSItemProvider() }
                    } else if photo.file == nil {
                        Text("사진 파일이 없어요.").foregroundStyle(.red)
                    }
                    Text("\(photo.no). \(photo.alt)").font(.callout)
                }
            }
        }
    }

    private func step(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
    }

    private var nowText: String {
        if guide.isFinished { return "모두 붙여 넣었어요. 이제 발행에서 예약하세요." }
        return switch guide.step {
        case .title: "제목을 복사했어요. 제목 칸을 누르고 ⌘V"
        case .body: "본문을 복사했어요. 본문 칸을 누르고 ⌘V"
        case .tags: "태그를 복사했어요. 발행 창의 태그 칸을 누르고 ⌘V"
        case nil: "제목 복사부터 시작하세요."
        }
    }

    private func copyButton(_ label: String, _ step: PasteGuide.Step, key: KeyEquivalent) -> some View {
        Button(guide.step == step ? "✓ \(label)" : label) { guide.copy(step, of: post) }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(key)
            .help("⌘\(String(key.character))")
    }
}

private struct Notice: View {
    let text: String
    var body: some View {
        Text(text).font(.callout).textSelection(.enabled).padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.18), in: .rect(cornerRadius: 6))
    }
}
