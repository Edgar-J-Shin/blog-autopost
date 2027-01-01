import AppKit
import Foundation
import Vision
import WebKit

/// 웹뷰에 보이는 글자와 그 위치. 페이지 코드는 읽지 않고, 화면을 사진처럼 찍어 글자를 알아봅니다.
/// 좌표는 웹뷰의 왼쪽 위가 (0, 0)입니다.
struct Screen: Sendable {
    struct Piece: Sendable {
        let text: String
        let box: CGRect
    }

    struct Line: Sendable {
        let text: String
        let box: CGRect
        let words: [Piece]      // 띄어쓰기로 나눈 조각
        let numbers: [Piece]    // 숫자만 모은 조각
    }

    var size: CGSize
    var lines: [Line]

    /// 줄 전체나 한 낱말이 정확히 이 한글인 곳. 옆의 동그라미나 아이콘이 O, 0, ✓로 붙어 읽히므로 한글만 견줍니다.
    func exact(_ text: String) -> [CGRect] {
        lines.flatMap { line -> [CGRect] in
            line.text.hangul == text ? [line.box] : line.words.filter { $0.text.hangul == text }.map(\.box)
        }
    }

    /// 띄어쓰기와 상관없이 이 글자가 있는 곳. 옆에 나란히 있는 다른 칸의 글이 한 줄로 읽히기도 해서, 줄이 아니라 그 글자의 자리만 돌려줍니다.
    func find(_ text: String) -> [CGRect] {
        let wanted = text.squeezed
        return lines.compactMap { line in
            for start in line.words.indices {
                var joined = "", box = CGRect.null
                for word in line.words[start...] {
                    joined += word.text.squeezed
                    box = box.union(word.box)
                    // 앞 낱말이 필요 없으면 다음 시작점에서 더 좁은 자리를 찾습니다.
                    if joined.contains(wanted) {
                        if !line.words[(start + 1)...].map(\.text.squeezed).joined().contains(wanted) { return box }
                        break
                    }
                }
            }
            return nil
        }
    }

    /// 글자를 조금 잘못 읽었더라도 이 문장으로 보이는 줄.
    func resembling(_ text: String) -> [Line] { lines.filter { Self.alike($0.text, text) } }

    /// 짧은 쪽의 이웃한 두 글자 묶음이 긴 쪽에 60% 이상 들어 있으면 같은 문장으로 봅니다.
    static func alike(_ a: String, _ b: String) -> Bool {
        let (short, long) = a.squeezed.count < b.squeezed.count ? (a.squeezed, b.squeezed) : (b.squeezed, a.squeezed)
        guard short.count >= 2 else { return !short.isEmpty && short == long }
        let pairs = zip(short, short.dropFirst()).map { String([$0, $1]) }
        return Double(pairs.filter(long.contains).count) >= 0.6 * Double(pairs.count)
    }

    @MainActor
    /// near를 주면 그 둘레만 크게 늘려 읽습니다. 날짜와 시각처럼 작고 붙어 있는 숫자에 씁니다.
    /// 숫자만 있으면 거꾸로 읽기도 해서("60 00"), 바로 위의 한글 줄까지 함께 자릅니다.
    static func read(_ web: WKWebView, near: CGRect? = nil) async throws -> Screen {
        let image = try await web.takeSnapshot(configuration: nil)
        guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw CocoaError(.fileReadCorruptFile) }
        let size = web.bounds.size
        return try await Task.detached(priority: .userInitiated) {
            if let near {
                let part = CGRect(x: near.minX - 20, y: near.minY - 56, width: near.width + 260, height: near.height + 70).intersection(CGRect(origin: .zero, size: size))
                return Screen(size: size, lines: try recognize(picture, part: part, of: size))
            }
            var screen = Screen(size: size, lines: try recognize(picture, part: CGRect(origin: .zero, size: size), of: size))
            // 맨 위의 작은 버튼(저장, 발행)은 전체 사진에서 자주 빠져서, 윗부분만 크게 한 번 더 읽습니다.
            let top = try recognize(picture, part: CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: min(110, size.height)), of: size)
            screen.lines += top.filter { new in !screen.lines.contains { $0.box.insetBy(dx: -4, dy: -4).contains(new.box.center) } }
            return screen
        }.value
    }

    /// 그림 파일 안의 글자. 글쓰기 화면에 들어갔는지 알아볼 때 씁니다.
    static func words(in file: URL) async -> [String] {
        await Task.detached {
            guard let data = try? Data(contentsOf: file), let picture = NSBitmapImageRep(data: data)?.cgImage,
                  let lines = try? recognize(picture, at: CGRect(x: 0, y: 0, width: 1, height: 1)) else { return [] }
            return lines.map(\.text).filter { $0.hangul.count >= 3 }
        }.value
    }

    /// 사진의 한 부분을 잘라, 글자가 충분히 커지게 늘려서 읽습니다.
    private static func recognize(_ picture: CGImage, part: CGRect, of size: CGSize) throws -> [Line] {
        let pixels = CGFloat(picture.width) / size.width
        guard let piece = picture.cropping(to: CGRect(x: part.minX * pixels, y: part.minY * pixels, width: part.width * pixels, height: part.height * pixels)) else { return [] }
        let zoom = max(1, (part.size == size ? 2 : 4) / pixels)
        return try recognize(zoom > 1 ? enlarged(piece, by: zoom) ?? piece : piece, at: part)
    }

    private static func enlarged(_ picture: CGImage, by zoom: CGFloat) -> CGImage? {
        let (width, height) = (Int(CGFloat(picture.width) * zoom), Int(CGFloat(picture.height) * zoom))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func recognize(_ picture: CGImage, at part: CGRect) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["ko-KR", "en-US"]
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: picture).perform([request])
        func place(_ box: CGRect) -> CGRect {
            CGRect(x: part.minX + box.minX * part.width, y: part.minY + (1 - box.maxY) * part.height, width: box.width * part.width, height: box.height * part.height)
        }
        return (request.results ?? []).compactMap { found -> Line? in
            guard let best = found.topCandidates(1).first else { return nil }
            func pieces(_ pattern: Regex<Substring>) -> [Piece] {
                best.string.matches(of: pattern).map { match in
                    let box = (try? best.boundingBox(for: match.range))?.boundingBox ?? found.boundingBox
                    return Piece(text: String(match.output), box: place(box))
                }
            }
            return Line(text: best.string, box: place(found.boundingBox), words: pieces(/\S+/), numbers: pieces(/[0-9]+/))
        }
    }
}

extension String {
    var hangul: String { filter { ("가"..."힣").contains($0) } }
    var squeezed: String { lowercased().filter { $0.isLetter || $0.isNumber } }
}
