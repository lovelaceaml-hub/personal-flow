import AppKit
import PersonalFlowCore

/// Reading and writing the WHOLE pasteboard: every item, every type, as raw bytes. A text-only
/// save would hand back a broken clipboard when he had an image, styled text or files copied.
@MainActor
enum PasteboardIO {

    static func snapshot(_ pasteboard: NSPasteboard = .general) -> PasteboardSnapshot {
        var items: [[PasteboardSnapshot.Entry]] = []
        for item in pasteboard.pasteboardItems ?? [] {
            var stored: [PasteboardSnapshot.Entry] = []
            for type in item.types {
                if let data = item.data(forType: type) {
                    stored.append(.init(type: type.rawValue, data: data))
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
            // Apps take the first type they understand, so keep the order they were offered in.
            for type in stored {
                item.setData(type.data, forType: NSPasteboard.PasteboardType(type.type))
            }
            return item
        }
        pasteboard.clearContents()
        return pasteboard.writeObjects(items) ? items.count : 0
    }
}
