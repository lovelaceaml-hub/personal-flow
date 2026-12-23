#if os(iOS)
import SwiftUI
import UIKit

/// Search is typed inside the extension. No search string enters the host document.
struct EmojiPanel: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.keyboardArrangement) private var arrangement
    let dictation: KeyboardDictation
    let privateTyping: Bool
    let needsGlobe: Bool
    weak var inputController: UIInputViewController?
    let nextKeyboard: () -> Void
    let onSelect: (String) -> Bool
    let onDelete: () -> Void
    let onClose: () -> Void

    @State private var catalog: EmojiCatalog?
    @State private var group = EmojiGroup.faces
    @State private var recent: [String] = []
    @State private var query: String?
    @State private var matches: [EmojiEntry] = []
    @AppStorage("emojiTone") private var tone = 0
    private static let tones = ["🖐️", "🖐🏻", "🖐🏼", "🖐🏽", "🖐🏾", "🖐🏿"]
    private static let toneNames = ["Default", "Light", "Medium light", "Medium", "Medium dark", "Dark"]

    private var items: [EmojiEntry] {
        if let query, !query.isEmpty { return matches }
        if group == .recent { return catalog?.recentEntries(recent) ?? [] }
        return catalog?.groups[group] ?? []
    }

    var body: some View {
        VStack(spacing: 3) {
            header
            if query == nil {
                grid
                categories
            } else {
                results
                searchKeys
            }
            footer
        }
        .padding(.horizontal, 5)
        .buttonStyle(.plain)
        .task {
            let loaded = await Task.detached(priority: .userInitiated) { EmojiCatalog.bundled }.value
            guard !Task.isCancelled else { return }
            catalog = loaded
            if !privateTyping {
                let saved = UserDefaults.standard.stringArray(forKey: EmojiRecents.key) ?? []
                recent = loaded.recentEntries(Array(saved.prefix(EmojiRecents.limit))).map(\.id)
                if !recent.isEmpty { group = .recent }
            }
            if let query { matches = loaded.search(query) }
            #if DEBUG
            dictation.emojiPanelReady = true
            #endif
        }
        .onChange(of: query) { _, text in
            matches = text.flatMap { catalog?.search($0) } ?? []
            #if DEBUG
            dictation.emojiMatchReady = matches.contains { $0.id == "👍" }
            #endif
        }
        .onChange(of: privateTyping) { _, isPrivate in
            if isPrivate {
                recent = []
                if group == .recent { group = .faces }
            } else if let catalog {
                let saved = UserDefaults.standard.stringArray(forKey: EmojiRecents.key) ?? []
                recent = catalog.recentEntries(Array(saved.prefix(EmojiRecents.limit))).map(\.id)
                if !recent.isEmpty { group = .recent }
            }
        }
        #if DEBUG
        .onChange(of: dictation.testAction) { _, action in
            switch action {
            case .searchEmoji: query = "thumbs up"
            case .selectEmoji:
                if let match = matches.first(where: { $0.id == "👍" }) { select(match.glyph(tone: 3)) }
            case .deleteEmoji: onDelete()
            case .closeEmoji: onClose()
            default: break
            }
        }
        #endif
    }

    /// One row of the panel. The open screen keeps its two ends on either side of the hinge.
    @ViewBuilder
    private func row<Leading: View, Trailing: View>(spacing: CGFloat, @ViewBuilder leading: () -> Leading,
                                                    @ViewBuilder trailing: () -> Trailing) -> some View {
        if arrangement == .standard {
            HStack(spacing: spacing) {
                leading()
                trailing()
            }
        } else {
            FoldSides(.panel) {
                HStack(spacing: spacing) {
                    leading()
                    Spacer(minLength: 0)
                }
                HStack(spacing: spacing) {
                    Spacer(minLength: 0)
                    trailing()
                }
            }
            .padding(.horizontal, -5)
        }
    }

    private var header: some View {
        row(spacing: 6) {
            Button {
                if query == nil { query = "" }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                    Text(query?.isEmpty == false ? (query ?? "") : "Search emoji")
                        .lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 0)
                }
                .font(.subheadline)
                .foregroundStyle(query == nil ? Color.secondary : Color.primary)
                .padding(.horizontal, 12)
                .frame(height: 35)
                .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            }
            .accessibilityLabel("Search emoji")
            .accessibilityValue(query ?? "")
            .accessibilityHint(query == nil ? "Opens the emoji search keyboard" : "Type with the letters below")
        } trailing: {
            if query != nil {
                Button("Cancel") { query = nil }
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.accentColor)
            } else if group == .recent && !recent.isEmpty {
                Button("Clear") {
                    recent = []
                    UserDefaults.standard.removeObject(forKey: EmojiRecents.key)
                }
                .font(.subheadline.weight(.medium))
                .accessibilityLabel("Clear recent emoji")
            }
            Menu {
                ForEach(0..<6, id: \.self) { index in
                    Button { tone = index } label: {
                        let text = "\(Self.tones[index]) \(Self.toneNames[index])"
                        if tone == index { Label(text, systemImage: "checkmark") } else { Text(text) }
                    }
                }
            } label: {
                Text(Self.tones[(0...5).contains(tone) ? tone : 0]).font(.system(size: 24))
                    .frame(width: 44, height: 40)
            }
            .accessibilityLabel("Skin tone")
        }
        .frame(height: 40)
    }

    @ViewBuilder private var grid: some View {
        if catalog == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
            Text(group == .recent ? "Your recently used emoji will appear here." : "Emoji unavailable.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Group {
                if arrangement == .standard {
                    emojiGrid([GridItem(.adaptive(minimum: 42, maximum: 60), spacing: 1)])
                } else {
                    GeometryReader { emojiGrid(openColumns(width: $0.size.width)) }
                }
            }
            .id(group)
            .accessibilityLabel(group.name)
        }
    }

    private func emojiGrid(_ columns: [GridItem]) -> some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(items) { entry in cell(entry) }
            }
        }
    }

    /// The open screen has the same number of emoji on each side, and none over the hinge.
    private func openColumns(width: CGFloat) -> [GridItem] {
        let sides = FoldSides.sides(.panel, width: width)
        let side = sides.left.upperBound - sides.left.lowerBound
        let count = max(1, Int(side / 46))
        var items = Array(repeating: GridItem(.fixed((side - CGFloat(count - 1)) / CGFloat(count)), spacing: 1), count: count * 2)
        items[count - 1].spacing = sides.right.lowerBound - sides.left.upperBound
        return items
    }

    private var categoryGroups: [EmojiGroup] { EmojiGroup.allCases.filter { !privateTyping || $0 != .recent } }

    @ViewBuilder
    private var categories: some View {
        if arrangement == .standard {
            scrollingCategories
        } else {
            let half = (categoryGroups.count + 1) / 2
            FoldSides(.panel) {
                HStack(spacing: 0) {
                    ForEach(categoryGroups.prefix(half), id: \.self) { categoryButton($0, width: nil) }
                }
                HStack(spacing: 0) {
                    ForEach(categoryGroups.dropFirst(half), id: \.self) { categoryButton($0, width: nil) }
                }
            }
            .padding(.horizontal, -5)
            .frame(height: 38)
        }
    }

    private func categoryButton(_ item: EmojiGroup, width: CGFloat?) -> some View {
        Button { group = item } label: {
            Image(systemName: item.icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(group == item ? Color.accentColor : Color.secondary)
                .frame(maxWidth: width ?? .infinity)
                .frame(width: width, height: 38)
                .background(group == item ? Color.accentColor.opacity(0.13) : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(group == item ? .isSelected : [])
    }

    private var scrollingCategories: some View {
        GeometryReader { proxy in
            let width = max(36, proxy.size.width / CGFloat(EmojiGroup.allCases.count))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(categoryGroups, id: \.self) { categoryButton($0, width: width) }
                }
            }
        }
        .frame(height: 38)
    }

    @ViewBuilder
    private var results: some View {
        if arrangement == .standard {
            resultList
        } else {
            // Over the right half, where the suggestions are.
            FoldSides(.panel) {
                Color.clear
                resultList
            }
            .padding(.horizontal, -5)
            .frame(height: 48)
        }
    }

    private var resultList: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 2) {
                ForEach(items) { entry in cell(entry).frame(width: 45) }
            }
        }
        .frame(height: 48)
        .overlay {
            if items.isEmpty { Text("No matching emoji").font(.callout).foregroundStyle(.secondary) }
        }
        .id(query)
    }

    private func cell(_ entry: EmojiEntry) -> some View {
        let glyph = entry.glyph(tone: tone)
        return Button { select(glyph) } label: {
            Text(glyph).font(.system(size: 30)).lineLimit(1).minimumScaleFactor(0.65)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(entry.name)
        .contextMenu {
            if !entry.variants.isEmpty {
                Button(entry.id) { select(entry.id) }
                ForEach(1...5, id: \.self) { index in
                    if entry.variants.count == 25 {
                        Menu(entry.glyph(tone: index)) {
                            ForEach(1...5, id: \.self) { partner in
                                let pair = entry.glyph(tone: index, partner: partner)
                                Button(pair) { select(pair) }
                            }
                        }
                    } else {
                        let single = entry.glyph(tone: index)
                        Button(single) { select(single) }
                    }
                }
            }
        }
    }

    private var searchKeys: some View {
        VStack(spacing: 4) {
            ForEach(["qwertyuiop", "asdfghjkl", "zxcvbnm"], id: \.self) { row in
                let inset = CGFloat(10 - row.count) * 14
                if arrangement == .standard {
                    searchRow(Array(row)).padding(.horizontal, inset)
                } else {
                    let halves = OpenKeyboard.halves(Array(row))
                    FoldSides(.panel) {
                        searchRow(Array(halves.left)).padding(.leading, inset)
                        searchRow(Array(halves.right)).padding(.trailing, inset)
                    }
                    .padding(.horizontal, -5)
                }
            }
        }
    }

    private func searchRow(_ letters: [Character]) -> some View {
        HStack(spacing: 4) {
            ForEach(letters, id: \.self) { letter in
                Button { appendQuery(String(letter)) } label: {
                    Text(String(letter)).font(.system(size: 22, weight: .medium))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(KeyboardPalette.key(scheme), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
        }
    }

    private var searchSpace: some View {
        Button { appendQuery(" ") } label: {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(KeyboardPalette.key(scheme))
                .frame(maxWidth: .infinity, minHeight: 42)
        }
        .accessibilityLabel("Space")
    }

    private var footer: some View {
        row(spacing: 5) {
            Button("ABC", action: onClose)
                .frame(width: 58, height: 44).contentShape(Rectangle())
                .accessibilityLabel("Return to letters")
            if needsGlobe {
                KeyboardGlobe(controller: inputController, fallback: nextKeyboard)
                    .frame(width: 44, height: 44)
            }
            if query != nil {
                searchSpace
            } else {
                Text(group.name).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity)
            }
        } trailing: {
            if query != nil && arrangement != .standard { searchSpace }
            Button {
                if var text = query {
                    if !text.isEmpty { text.removeLast() }
                    query = text
                } else {
                    onDelete()
                }
            } label: {
                Image(systemName: "delete.backward").font(.system(size: 19))
                    .frame(width: 58, height: 44).contentShape(Rectangle())
            }
            .buttonRepeatBehavior(.enabled)
            .accessibilityLabel(query == nil ? "Backspace" : "Delete search character")
        }
        .font(.subheadline.weight(.semibold))
        .frame(height: 44)
    }

    private func appendQuery(_ character: String) {
        guard let query, query.count < 32 else { return }
        self.query = query + character
    }

    private func select(_ glyph: String) {
        guard onSelect(glyph) else { return }
        if !privateTyping {
            let updated = EmojiRecents.record(glyph)
            // Keep the recents he is tapping in place. They reorder when the panel opens again.
            if query != nil || group != .recent { recent = updated }
        }
        query = nil
    }
}

/// Give UIKit all touch events so a long press opens the system keyboard list.
struct KeyboardGlobe: UIViewRepresentable {
    weak var controller: UIInputViewController?
    let fallback: () -> Void

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "globe"), for: .normal)
        button.tintColor = .label
        button.accessibilityLabel = "Next keyboard"
        if let controller {
            button.addTarget(controller, action: #selector(UIInputViewController.handleInputModeList(from:with:)),
                             for: .allTouchEvents)
        } else {
            button.addAction(UIAction { _ in fallback() }, for: .touchUpInside)
        }
        return button
    }

    func updateUIView(_ uiView: UIButton, context: Context) {}
}
#endif
