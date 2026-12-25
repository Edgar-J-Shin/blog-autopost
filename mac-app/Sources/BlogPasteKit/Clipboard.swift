import AppKit

public enum Clipboard {
    /// 서식 있는 글은 HTML과 일반 글자를 함께 올립니다. 붙여 넣는 쪽이 받을 수 있는 것을 고릅니다.
    @discardableResult
    public static func copy(text: String, html: String? = nil, to pasteboard: NSPasteboard = .general) -> Bool {
        let item = NSPasteboardItem()
        if let html { item.setString(html, forType: .html) }
        item.setString(text, forType: .string)
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }
}
