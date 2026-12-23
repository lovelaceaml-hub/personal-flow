import AppKit

/// A menu bar app gets no main menu by itself, and without one ⌘C, ⌘V, ⌘Z and ⌘W do nothing in
/// the Personal Flow window.
@MainActor
enum MainMenu {
    static func make() -> NSMenu {
        let main = NSMenu()
        add("Personal Flow", to: main, items: [
            ("Hide Personal Flow", #selector(NSApplication.hide(_:)), "h"),
            ("Close Window", #selector(NSWindow.performClose(_:)), "w"),
            nil,
            ("Quit Personal Flow", #selector(NSApplication.terminate(_:)), "q")
        ])
        add("Edit", to: main, items: [
            ("Undo", Selector(("undo:")), "z"),
            ("Redo", Selector(("redo:")), "Z"),
            nil,
            ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSText.selectAll(_:)), "a")
        ])
        return main
    }

    private static func add(_ title: String, to main: NSMenu, items: [(String, Selector, String)?]) {
        let menu = NSMenu(title: title)
        for item in items {
            if let (title, action, key) = item {
                menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            } else {
                menu.addItem(.separator())
            }
        }
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        root.submenu = menu
        main.addItem(root)
    }
}
