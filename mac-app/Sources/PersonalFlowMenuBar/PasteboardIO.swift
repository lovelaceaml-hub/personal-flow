import AppKit
import PersonalFlowCore

/// Reading and writing the WHOLE pasteboard — every item, every type, as raw bytes.
///
/// Extracted from `Paster` in Phase 4 because Command Mode's ⌘C fallback needs exactly the
/// same care: if Anthony had an image, some RTF or a list of file URLs on the clipboard when
/// he held the key, a string-only save hands him back a broken clipboard, which is worse
/// than not restoring at all. One implementation, used by both paths.
@MainActor
enum PasteboardIO {

    static func snapshot(_ pasteboard: NSPasteboard = .general) -> PasteboardSnapshot {
        var items: [[String: Data]] = []
        for item in pasteboard.pasteboardItems ?? [] {
            var stored: [String: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    stored[type.rawValue] = data
                }
            }
            items.append(stored)
        }
        return PasteboardSnapshot(changeCount: pasteboard.changeCount, items: items)
    }

    /// Put a snapshot back. Returns how many items were written.
    @discardableResult
    static func write(_ saved: PasteboardSnapshot, to pasteboard: NSPasteboard = .general) -> Int {
        let items = saved.items.map { stored -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in stored {
                item.setData(data, forType: NSPasteboard.PasteboardType(type))
            }
            return item
        }
        pasteboard.clearContents()
        pasteboard.writeObjects(items)
        return items.count
    }
}
