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

    /// The marks clipboard managers look for (nspasteboard.org). Concealed means private, transient means
    /// it is gone again in a moment.
    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    /// Put dictated text on the clipboard without clipboard managers keeping it.
    static func writeDictated(_ text: String, briefly: Bool, to pasteboard: NSPasteboard = .general) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: concealed)
        if briefly { item.setData(Data(), forType: transient) }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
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
