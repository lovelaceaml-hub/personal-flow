import SwiftUI

/// One record in a list, the same on both devices: where it came from, its words, and when.
/// Only an item with a problem carries a status.
public struct RecordRow<Menu: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let record: FlowRecord
    private let showsCopy: Bool
    private let isRetrying: Bool
    private let open: () -> Void
    private let copy: (String) -> Void
    private let retry: (HistoryItem) -> Void
    private let menu: Menu

    /// Leave Copy out where the open item, which has its own, is beside the list. `menu` is what a long
    /// press or a right click offers. It belongs to the row's button: on a list row around the button,
    /// a long press opens the record and the menu never comes.
    public init(_ record: FlowRecord, showsCopy: Bool = true, isRetrying: Bool = false, open: @escaping () -> Void,
                copy: @escaping (String) -> Void, retry: @escaping (HistoryItem) -> Void, @ViewBuilder menu: () -> Menu) {
        self.record = record
        self.showsCopy = showsCopy
        self.isRetrying = isRetrying
        self.open = open
        self.copy = copy
        self.retry = retry
        self.menu = menu()
    }

    private var isLarge: Bool { typeSize.isAccessibilitySize }
    /// The room beside a Copy icon inside its target, so Retry ends where the icons do.
    private static var copyMargin: CGFloat { (FlowTheme.target - 18) / 2 }
    private var target: CGFloat { FlowTheme.target }

    public var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 12) {
                    if !isLarge {
                        Image(systemName: record.symbol).foregroundStyle(.secondary).frame(width: 22)
                    }
                    words
                    if !isLarge { time }
                }
                .padding(.vertical, 8)
                .frame(minHeight: target)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { menu }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isButton)
            if !isLarge { action }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(record.title)
                .fontWeight(record.isTitled ? .semibold : .regular)
                .lineLimit(record.isTitled && !isLarge ? 1 : 2)
            if let detail = record.detail, badge == nil {
                Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            if let badge {
                Text([badge, record.detail].compactMap(\.self).joined(separator: " · "))
                    .font(.footnote.weight(needsAttention ? .semibold : .regular))
                    .foregroundStyle(needsAttention ? AnyShapeStyle(FlowTheme.attention) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            if isLarge { time }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var time: some View {
        HStack(spacing: 4) {
            if case .note(let note) = record, note.pinned { Image(systemName: "pin.fill").imageScale(.small) }
            // "now" and "5m" move on while the list stays on screen.
            TimelineView(.everyMinute) { Text(FlowWords.rowTime(record.date, now: max($0.date, record.date))).monospacedDigit() }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize()
    }

    @ViewBuilder private var action: some View {
        if let item, item.needsRetry {
            Button { retry(item) } label: {
                if isRetrying { ProgressView().controlSize(.small) } else { Text("Retry") }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isRetrying)
            .fixedSize()
            .padding(.leading, 12)
            .padding(.trailing, showsCopy ? Self.copyMargin : 0)
            .frame(minHeight: target)
        } else if showsCopy {
            // The same width in every row, so the times line up.
            if let text = record.copyText { CopyButton { copy(text) } } else { Color.clear.frame(width: target, height: target) }
        }
    }

    private var item: HistoryItem? { if case .dictation(let item) = record { item } else { nil } }
    private var badge: String? { item?.badge }
    private var needsAttention: Bool { item?.needsAttention == true }

    private var spoken: String {
        var parts = [record.title, record.detail, badge, record.sourceLabel].compactMap(\.self)
        if case .note(let note) = record, note.pinned { parts.append("Pinned") }
        parts.append(FlowWords.moment(record.date)) // Stays true however long the row is on screen.
        return parts.joined(separator: ", ")
    }
}

extension RecordRow where Menu == EmptyView {
    /// A row without a menu.
    public init(_ record: FlowRecord, showsCopy: Bool = true, isRetrying: Bool = false, open: @escaping () -> Void,
                copy: @escaping (String) -> Void, retry: @escaping (HistoryItem) -> Void) {
        self.init(record, showsCopy: showsCopy, isRetrying: isRetrying, open: open, copy: copy, retry: retry) { EmptyView() }
    }
}

extension View {
    /// Marks the row whose page is open beside the list.
    public func selectedRow(_ selected: Bool) -> some View {
        listRowBackground(selected ? SelectedRow() : nil)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SelectedRow: View {
    @Environment(\.flowCard) private var fill

    var body: some View { Rectangle().fill(fill).overlay(Rectangle().fill(.tint.opacity(0.14))) }
}

/// What a long press or a right click offers for a record. The same actions are on its open page.
public struct RecordMenu: View {
    private let model: RecordsModel
    private let record: FlowRecord
    private let delete: (FlowRecord) -> Void

    /// `delete` decides how: a meeting is asked about first, the rest can be undone.
    public init(model: RecordsModel, record: FlowRecord, delete: @escaping (FlowRecord) -> Void) {
        self.model = model
        self.record = record
        self.delete = delete
    }

    public var body: some View {
        if let text = record.copyText {
            Button("Copy", systemImage: "doc.on.doc") { model.actions?.copyText(text) }
        }
        switch record {
        case .note(let note):
            Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") { model.togglePin(note) }
        case .dictation(let item):
            if item.canRetry { Button("Retry", systemImage: "arrow.clockwise") { Task { await model.retry(item) } } }
            if item.audioRelPath != nil {
                let playing = model.actions?.playingHistoryID == item.id
                Button(playing ? "Stop" : "Play", systemImage: playing ? "stop" : "play") { model.play(item) }
            }
            if item.hasOriginal {
                Button("Original", systemImage: "text.quote") {
                    model.showingOriginal.insert(record.id)
                    model.open(record.id)
                }
            }
            if !item.bestText.isEmpty {
                Menu("Rewrite", systemImage: "wand.and.sparkles") {
                    ForEach(WritingTransformPreset.allCases, id: \.self) { preset in
                        Button(preset.displayName) {
                            model.open(record.id)
                            Task { await model.rewrite(item, with: preset.spec) }
                        }
                    }
                }
                Button("Teach word", systemImage: "character.book.closed") { model.startTeaching(item) }
                Button("Save as note", systemImage: "note.text.badge.plus") { model.saveAsNote(item) }
            }
        case .meeting:
            EmptyView()
        }
        Button("Delete", systemImage: "trash", role: .destructive) { delete(record) }
    }
}

/// A Copy icon that turns into a check for a moment, so a copy never needs a message.
public struct CopyButton: View {
    @State private var copied = 0
    @State private var showsCheck = false
    private let label: String?
    private let action: () -> Void

    /// With a label it is the main action of a page, without one an icon in a row.
    public init(_ label: String? = nil, action: @escaping () -> Void) {
        self.label = label
        self.action = action
    }

    public var body: some View {
        let symbol = showsCheck ? "checkmark" : "doc.on.doc"
        Group {
            if let label {
                Button { act() } label: {
                    Label(showsCheck ? "Copied" : label, systemImage: symbol).fontWeight(.semibold)
                }
                .flowProminent()
            } else {
                Button { act() } label: {
                    Image(systemName: symbol).frame(width: FlowTheme.target, height: FlowTheme.target).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(showsCheck ? "Copied" : "Copy")
            }
        }
        .task(id: copied) {
            guard copied > 0 else { return }
            showsCheck = true
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            showsCheck = false
        }
    }

    private func act() {
        action()
        copied += 1
    }
}

/// Buttons side by side, continuing on the next line when they do not fit.
public struct WrapLayout: Layout {
    private let spacing: CGFloat

    public init(spacing: CGFloat = 8) { self.spacing = spacing }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(for: subviews, width: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(for: subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        return subviews.map { view in
            let ideal = view.sizeThatFits(.unspecified)
            let size = ideal.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : ideal
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            defer {
                x += size.width + spacing
                line = max(line, size.height)
            }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}
