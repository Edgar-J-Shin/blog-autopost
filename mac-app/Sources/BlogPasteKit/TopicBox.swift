import SwiftUI

/// 주제를 적는 칸. 글과 그림을 만들고, 고르면 발행까지 이어 갑니다.
struct TopicBox: View {
    @ObservedObject var writer: TopicWriter
    @AppStorage("topicPictures") private var pictures = 2
    @AppStorage("readFirst") private var readFirst = false
    @State private var topic = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("주제로 글 쓰기").font(.headline)
            TextField("예: 겨울철 스마트폰 배터리 아끼는 법", text: $topic, axis: .vertical).lineLimit(2...4).disabled(writer.isWorking)
            HStack {
                Picker("그림", selection: $pictures) { ForEach(0..<5, id: \.self) { Text("\($0)개").tag($0) } }.fixedSize()
                Toggle("발행 전에 읽어 보기", isOn: $readFirst)
            }
            .disabled(writer.isWorking)
            if writer.isWorking {
                HStack {
                    ProgressView().controlSize(.small)
                    Button("멈추기") { writer.stop() }
                }
            } else {
                Button(readFirst ? "글과 그림 만들기" : "글과 그림 만들어 발행까지 하기") { writer.start(topic: topic, pictures: pictures, publishing: !readFirst) }
                    .buttonStyle(.borderedProminent)
                    .disabled(topic.allSatisfy(\.isWhitespace))
            }
            Text(message).font(.callout).textSelection(.enabled)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.purple.opacity(0.1), in: .rect(cornerRadius: 6))
    }

    private var message: String {
        switch writer.state {
        case .idle: readFirst ? "몇 분 걸려요. 다 되면 아래에서 읽어 볼 수 있어요." : "몇 분 걸려요. 다 되면 10분쯤 뒤로 예약해 발행해요."
        case .working(let text), .stopped(let text), .done(let text): text
        }
    }
}
