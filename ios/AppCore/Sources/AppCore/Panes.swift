import SwiftUI
#if os(iOS)
import UIKit
#endif

/// How a tab uses the screen it has. A closed or ordinary phone shows one page at a time. An open Duo
/// shows two, on either side of its hinge.
enum PaneArrangement: Equatable, Sendable {
    case single
    /// List on the left. `leading` is its width.
    case beside(leading: CGFloat, gap: CGFloat)
    /// Half open like a laptop: the open item stands up and the list lies flat.
    case stacked(top: CGFloat, gap: CGFloat)
    /// The same while the keyboard covers the lower half: only the page the person types in, above the hinge.
    case standing(top: CGFloat, showsList: Bool)

    /// Kept free at the hinge, besides the margin inside each page.
    static let gutter: CGFloat = 24
    static let margin: CGFloat = 16
    private static let narrowestPane: CGFloat = 280
    /// Room for a title, the search field, the filter and two rows.
    private static let lowestList: CGFloat = 260

    /// `isSearching`: the keyboard belongs to the list and not to the open item.
    init(size: CGSize, hinge: CGRect?, isHalfOpen: Bool, isSearching: Bool = false) {
        self = .single
        if let hinge, hinge.height > hinge.width {
            let gap = max(Self.gutter, hinge.width - 2 * Self.margin)
            let leading = hinge.midX - gap / 2
            if min(leading, size.width - leading - gap) >= Self.narrowestPane { self = .beside(leading: leading, gap: gap) }
        } else if let hinge, isHalfOpen, hinge.midY > 0 {
            let gap = max(Self.gutter, hinge.height - 2 * Self.margin)
            let top = hinge.midY - gap / 2
            self = size.height - top - gap >= Self.lowestList
                ? .stacked(top: top, gap: gap) : .standing(top: min(top, size.height), showsList: isSearching)
        } else if size.width >= 2 * Self.narrowestPane + 40 {
            // Open and upright. The hinge runs across both pages, so only the page margins part them.
            self = .beside(leading: (size.width * 0.46).rounded(), gap: 0)
        }
    }

    /// The tabs can stand beside the pages. Only a page next to them has to leave room for them.
    func insets(beside tabs: EdgeInsets) -> (side: EdgeInsets, main: EdgeInsets) {
        let all = EdgeInsets(top: 0, leading: tabs.leading, bottom: 0, trailing: tabs.trailing)
        guard case .beside = self else { return (all, all) }
        return (EdgeInsets(top: 0, leading: tabs.leading, bottom: 0, trailing: 0),
                EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: tabs.trailing))
    }

    /// Where the list and the open item go.
    func frames(in size: CGSize) -> (side: CGRect, main: CGRect) {
        switch self {
        case .single:
            return (CGRect(origin: .zero, size: size), .zero)
        case .beside(let leading, let gap):
            return (CGRect(x: 0, y: 0, width: leading, height: size.height),
                    CGRect(x: leading + gap, y: 0, width: max(0, size.width - leading - gap), height: size.height))
        case .stacked(let top, let gap):
            return (CGRect(x: 0, y: top + gap, width: size.width, height: max(0, size.height - top - gap)),
                    CGRect(x: 0, y: 0, width: size.width, height: min(top, size.height)))
        case .standing(let top, let showsList):
            let page = CGRect(x: 0, y: 0, width: size.width, height: top)
            // The covered page keeps its place below, so it is still there when the keyboard goes.
            let below = CGRect(x: 0, y: top, width: size.width, height: max(0, size.height - top))
            return showsList ? (page, below) : (below, page)
        }
    }

    /// The list has only the lower half of the screen.
    var isLow: Bool { if case .stacked = self { true } else { false } }

    /// The recording bar goes with the list, and with the open item while the list is covered.
    var barIsWithItem: Bool { if case .standing(_, false) = self { true } else { false } }
    private var hidesList: Bool { barIsWithItem }
    private var hidesItem: Bool { if case .standing(_, true) = self { true } else { false } }

    func hides(list: Bool) -> Bool { list ? hidesList : hidesItem }
}

#if os(iOS)
/// What a tab pushes: a list of its own, then the open item.
private enum Pushed: Hashable { case list, item }

/// A tab with a list and the item opened from it. On one page the item is pushed over the list. On two it
/// stays beside it. The list is the same view either way, so its search and scroll position stay put.
struct Panes<Side: View, Inner: View, Main: View>: View {
    let host: SessionHost
    /// A list between the first page and the item is open. On two pages it always is, so neither is empty.
    private let showsList: Binding<Bool>?
    /// The item is open. On two pages this changes nothing, because its page is always there.
    @Binding var showsMain: Bool
    @State private var isSearching = false
    private let side: (PaneArrangement) -> Side
    private let inner: (PaneArrangement) -> Inner
    private let main: (PaneArrangement) -> Main

    init(host: SessionHost, showsList: Binding<Bool>, showsMain: Binding<Bool>, @ViewBuilder side: @escaping (PaneArrangement) -> Side,
         @ViewBuilder list: @escaping (PaneArrangement) -> Inner, @ViewBuilder main: @escaping (PaneArrangement) -> Main) {
        self.host = host
        self.showsList = showsList
        _showsMain = showsMain
        self.side = side
        inner = list
        self.main = main
    }

    private func path(_ arrangement: PaneArrangement) -> Binding<[Pushed]> {
        Binding(
            get: {
                let list: [Pushed] = showsList.map { $0.wrappedValue || arrangement != .single ? [.list] : [] } ?? []
                return list + (arrangement == .single && showsMain ? [.item] : [])
            },
            // Unfolding takes the page off the stack too, and that must not close the item.
            set: { left in
                guard arrangement == .single else { return }
                if !left.contains(.item) { showsMain = false }
                if !left.contains(.list) { showsList?.wrappedValue = false }
            }
        )
    }

    var body: some View {
        GeometryReader { space in
            let arrangement = PaneArrangement(in: space, isSearching: isSearching)
            let insets = arrangement.insets(beside: space.safeAreaInsets)
            let hasNoRoom = space.size.height < 1
            PaneLayout(arrangement: arrangement) {
                NavigationStack(path: path(arrangement)) {
                    side(arrangement)
                        .page(insets.side)
                        .navigationDestination(for: Pushed.self) { pushed in
                            switch pushed {
                            case .list: inner(arrangement).page(insets.side)
                            case .item: main(.single).page(insets.main).navigationBarTitleDisplayMode(.inline)
                            }
                        }
                }
                .recordingBar(host, isShown: !arrangement.barIsWithItem)
                .covered(arrangement.hides(list: true))
                .environment(\.reportSearching, ReportSearching { isSearching = $0 })
                // No navigation stack of its own, because it has no bar and pushes nothing.
                if arrangement != .single {
                    main(arrangement).page(insets.main)
                        .recordingBar(host, isShown: arrangement.barIsWithItem)
                        .covered(arrangement.hides(list: false))
                }
            }
            .task(id: hasNoRoom) {
                // iOS usually corrects this by itself at once, and then this task is cancelled.
                guard hasNoRoom else { return }
                for _ in 0..<20 {
                    do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                    UITabBarController.layOutCurrent()
                }
            }
        }
        .background(Color(.systemGroupedBackground))
        .environment(\.flowCard, AnyShapeStyle(Color(.secondarySystemGroupedBackground)))
    }
}

extension PaneArrangement {
    @MainActor init(in space: GeometryProxy, isSearching: Bool = false) {
        guard #available(iOS 27.1, *) else {
            self.init(size: space.size, hinge: nil, isHalfOpen: false)
            return
        }
        let hinge = space.reservedRegions(kind: .division, options: .includeInactive).first
        self.init(size: space.size, hinge: hinge?.frame, isHalfOpen: hinge?.isActive == true, isSearching: isSearching)
    }
}

extension Panes where Inner == EmptyView {
    init(host: SessionHost, showsMain: Binding<Bool> = .constant(false), @ViewBuilder side: @escaping (PaneArrangement) -> Side,
         @ViewBuilder main: @escaping (PaneArrangement) -> Main) {
        self.host = host
        showsList = nil
        _showsMain = showsMain
        self.side = side
        inner = { _ in EmptyView() }
        self.main = main
    }
}

private extension UITabBarController {
    /// While a Duo unfolds, iOS stretches the tab bar over the whole screen on its way from the bottom to the
    /// side, and sometimes leaves it there. All of it then counts as a bottom inset, so the pages have no
    /// height and the hinge is not reported. Laying the tabs out once more puts it right.
    static func layOutCurrent() {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        for window in windows {
            var controllers = [window.rootViewController].compactMap(\.self)
            while let next = controllers.popLast() {
                if let tabs = next as? UITabBarController {
                    tabs.view.setNeedsLayout()
                    tabs.view.layoutIfNeeded()
                }
                controllers += next.children
            }
        }
    }
}

private struct PaneLayout: Layout {
    let arrangement: PaneArrangement

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrangement.frames(in: bounds.size)
        for (view, frame) in zip(subviews, [frames.side, frames.main]) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

/// Tells the pages that the keyboard belongs to the list's search.
private struct ReportSearching: Equatable, Sendable {
    let report: @MainActor (Bool) -> Void
    init(_ report: @escaping @MainActor (Bool) -> Void) { self.report = report }
    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

private extension EnvironmentValues {
    @Entry var pageInsets = EdgeInsets()
    @Entry var reportSearching: ReportSearching?
}

extension View {
    /// iOS insets every navigation stack for the tabs, also one that is nowhere near them.
    fileprivate func page(_ insets: EdgeInsets) -> some View {
        safeAreaPadding(insets)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .ignoresSafeArea(.container, edges: .horizontal)
            .environment(\.pageInsets, insets)
    }

    /// Keeps a page alive, with its search and place, while the keyboard covers its half of the screen.
    fileprivate func covered(_ isCovered: Bool) -> some View {
        overlay { if isCovered { Color(.systemGroupedBackground).ignoresSafeArea() } }
            .allowsHitTesting(!isCovered)
            .accessibilityHidden(isCovered)
    }

    /// Lists line up with the recording bar and with the page beside them.
    func paneList() -> some View { modifier(PaneList()) }
}

/// The search of a list and what it shows, above it. The system's search field sits in the navigation bar,
/// which leaves a hole next to it for the tabs on an open Duo.
struct ListHeader<Filter: View>: View {
    var search: Binding<String>?
    var prompt = "Search"
    @ViewBuilder let filter: Filter
    @FocusState private var searching: Bool
    @Environment(\.reportSearching) private var reportSearching

    var body: some View {
        VStack(spacing: 8) {
            if let search {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField(prompt, text: search)
                        .focused($searching)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .frame(minHeight: 44)
                    if !search.wrappedValue.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") { search.wrappedValue = "" }
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .padding(.trailing, -12)
                    }
                }
                .padding(.horizontal, 12)
                .background(Color(.tertiarySystemFill), in: Capsule())
                .contentShape(Capsule())
                .onTapGesture { searching = true }
            }
            filter
                .pickerStyle(.segmented)
                .labelsHidden()
        }
        .padding(.horizontal, PaneArrangement.margin)
        .padding(.bottom, 8)
        .onChange(of: searching) { _, now in reportSearching?.report(now) }
    }
}

extension UIApplication {
    /// Ends a search when something from its results is opened. On a half open Duo it would be behind them.
    static func endTyping() { shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
}

private struct PaneList: ViewModifier {
    @Environment(\.pageInsets) private var insets

    func body(content: Content) -> some View {
        // A list insets the words inside its cards for the tabs, and not the cards. Margins move both.
        content
            .contentMargins(.leading, PaneArrangement.margin + insets.leading, for: .scrollContent)
            .contentMargins(.trailing, PaneArrangement.margin + insets.trailing, for: .scrollContent)
            // Without a heading first, a list leaves a hole under the search.
            .contentMargins(.top, 4, for: .scrollContent)
            .listSectionSpacing(.compact)
            .ignoresSafeArea(.container, edges: .horizontal)
    }
}

/// Keeps showing the last page while a phone slides it away. Beside a list nothing slides, so nothing is kept.
struct Lingering<Value: Equatable, Content: View>: View {
    let value: Value?
    let isOn: Bool
    @ViewBuilder let content: (Value?) -> Content
    @State private var last: Value?

    var body: some View {
        content(value ?? (isOn ? last : nil))
            .onChange(of: value, initial: true) { _, next in if let next { last = next } }
    }
}
#endif
