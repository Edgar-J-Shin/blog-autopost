import CoreGraphics
import Foundation

/// 달력에서 읽은 숫자 몇 개로 칸의 간격을 알아내, 읽지 못한 날짜의 위치까지 계산합니다. 일요일부터 시작하는 달력입니다.
struct MonthGrid {
    private let origin: CGPoint
    private let step: CGSize
    private let offset: Int     // 1일 앞의 빈칸 수

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }()

    init?(year: Int, month: Int, numbers: [Screen.Piece]) {
        guard let first = Self.calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { return nil }
        let blanks = Self.calendar.component(.weekday, from: first) - 1
        let points = numbers.compactMap { piece -> (column: Int, row: Int, at: CGPoint)? in
            guard let day = Int(piece.text), (1...31).contains(day) else { return nil }
            return ((blanks + day - 1) % 7, (blanks + day - 1) / 7, CGPoint(x: piece.box.midX, y: piece.box.midY))
        }
        // 잘못 읽은 숫자에 끌려가지 않도록 두 점씩 구한 값의 중앙값을 씁니다.
        func median(_ values: [CGFloat]) -> CGFloat? { values.isEmpty ? nil : values.sorted()[values.count / 2] }
        var widths: [CGFloat] = [], heights: [CGFloat] = []
        for (i, a) in points.enumerated() {
            for b in points[(i + 1)...] {
                if a.column != b.column { widths.append((a.at.x - b.at.x) / CGFloat(a.column - b.column)) }
                if a.row != b.row { heights.append((a.at.y - b.at.y) / CGFloat(a.row - b.row)) }
            }
        }
        guard let width = median(widths), let height = median(heights), width > 12, height > 12,
              let x = median(points.map { $0.at.x - CGFloat($0.column) * width }),
              let y = median(points.map { $0.at.y - CGFloat($0.row) * height }) else { return nil }
        let fitting = points.filter {
            abs($0.at.x - x - CGFloat($0.column) * width) < width / 3 && abs($0.at.y - y - CGFloat($0.row) * height) < height / 3
        }
        guard fitting.count >= 8, fitting.count * 3 >= points.count * 2 else { return nil }
        origin = CGPoint(x: x, y: y)
        step = CGSize(width: width, height: height)
        offset = blanks
    }

    func center(of day: Int) -> CGPoint {
        let index = offset + day - 1
        return CGPoint(x: origin.x + CGFloat(index % 7) * step.width, y: origin.y + CGFloat(index / 7) * step.height)
    }

    /// 달력 오른쪽 끝(토요일) 칸의 가로 위치. 다음 달 화살표가 이 위에 있습니다.
    var lastColumnX: CGFloat { origin.x + 6 * step.width }
}
