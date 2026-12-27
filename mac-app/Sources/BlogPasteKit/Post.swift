import Foundation

/// 저장소의 posts/<글>/paste/post.json. src/package/app_data.py가 만듭니다.
public struct Post: Identifiable, Equatable, Sendable {
    public struct Photo: Decodable, Equatable, Sendable {
        public let no: Int
        public let file: String?
        public let alt: String
    }

    public let id: String
    public let title: String
    public let tags: [String]
    public let scheduleAt: Date
    public let html: String
    public let text: String
    public let photos: [Photo]
    public let warnings: [String]

    public var tagLine: String { tags.map { "#\($0)" }.joined(separator: " ") }

    public init(id: String, json: Data) throws {
        struct File: Decodable {
            let title: String, tags: [String], schedule_at: Date, html: String, text: String
            let images: [Photo], warnings: [String]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = try decoder.decode(File.self, from: json)
        self.id = id
        title = file.title
        tags = file.tags
        scheduleAt = file.schedule_at
        html = file.html
        text = file.text
        photos = file.images
        warnings = file.warnings
    }

    /// 추천 시각. 지났으면 같은 시각의 다음 날입니다.
    public func nextSlot(now: Date = .now) -> Date {
        var slot = scheduleAt
        while slot < now.addingTimeInterval(1800) { slot += 86400 }      // 한국은 서머타임이 없어 하루가 늘 24시간
        return slot
    }

    /// 네이버 예약은 10분 단위라 다음 10분으로 올립니다.
    public static func tenMinutes(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 600).rounded(.up) * 600)
    }

    /// 예약 화면에 그대로 옮겨 적을 수 있게 늘 한국 시간으로 보여 줍니다.
    public var scheduleText: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.timeZone = TimeZone(identifier: "Asia/Seoul")
        f.dateFormat = "M월 d일(E) HH:mm"
        return f.string(from: scheduleAt)
    }
}
