import AppKit
import WebKit

/// SVG 그림을 PNG로 바꿉니다. 네트워크와 스크립트를 막은 빈 웹뷰에서 그립니다.
@MainActor
enum Drawing {
    static let size = CGSize(width: 1200, height: 675)

    /// 그림으로 쓸 수 없는 SVG면 nil.
    static func png(svg: String) async throws -> Data? {
        let svg = svg.trimmingCharacters(in: .whitespacesAndNewlines)
        guard svg.hasPrefix("<svg"), (try? XMLDocument(xmlString: svg)) != nil,
              svg.range(of: #"<(script|foreignObject|image|iframe)\b|\bon\w+\s*=|(href|src)\s*=\s*["'](?!#)|url\(\s*["']?(?!#)"#, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        let page = """
            <!DOCTYPE html><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
            <style>html,body{margin:0;background:#fff;overflow:hidden}svg{display:block;width:\(Int(size.width))px;height:\(Int(size.height))px}</style>\(svg)
            """
        let loaded = Loaded()
        web.navigationDelegate = loaded
        web.loadHTMLString(page, baseURL: nil)
        for _ in 0..<100 where !loaded.done { try await Task.sleep(for: .milliseconds(100)) }
        guard loaded.done else { return nil }
        let image = try await web.takeSnapshot(configuration: nil)
        guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let flat = resized(picture) else { return nil }
        return NSBitmapImageRep(cgImage: flat).representation(using: .png, properties: [:])
    }

    /// 화면 배율과 상관없이 늘 같은 크기로 맞춥니다.
    private static func resized(_ picture: CGImage) -> CGImage? {
        let box = CGRect(origin: .zero, size: size)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(.white)
        context.fill(box)
        context.draw(picture, in: box)
        return context.makeImage()
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        var done = false
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.request.url?.scheme == "about" ? .allow : .cancel
        }
    }
}
