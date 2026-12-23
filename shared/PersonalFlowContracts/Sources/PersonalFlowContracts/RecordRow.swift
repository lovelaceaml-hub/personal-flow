import SwiftUI

/// One record in a list, the same on both devices: where it came from, its words, and when.
/// Only an item with a problem carries a status.
public struct RecordRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let record: FlowRecord
    private let showsCopy: Bool
    private let isRetrying: Bool
    private let open: () -> Void
    private let copy: (String) -> Void
    private let retry: (HistoryItem) -> Void

    /// Leave Copy out where the open item, which has its own, is beside the list.
    public init(_ record: FlowRecord, showsCopy: Bool = true, isRetrying: Bool = false, open: @escaping () -> Void,
                copy: @escaping (String) -> Void, retry: @escaping (HistoryItem) -> Void) {
        self.record = record
        self.showsCopy = showsCopy
        self.isRetrying = isRetrying
        self.open = open
        self.copy = copy
        self.retry = retry
    }

    private var isLarge: Bool { typeSize.isAccessibilitySize }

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
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
            Text(FlowWords.rowTime(record.date)).monospacedDigit()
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
            .frame(minHeight: 44)
        } else if showsCopy {
            // The same width in every row, so the times line up.
            if let text = record.copyText { CopyButton { copy(text) } } else { Color.clear.frame(width: 44, height: 44) }
        }
    }

    private var item: HistoryItem? { if case .dictation(let item) = record { item } else { nil } }
    private var badge: String? { item?.badge }
    private var needsAttention: Bool { item?.needsAttention == true }

    private var spoken: String {
        var parts = [record.title, record.detail, badge, record.sourceLabel].compactMap(\.self)
        if case .note(let note) = record, note.pinned { parts.append("Pinned") }
        parts.append(record.date.formatted(.relative(presentation: .named)))
        return parts.joined(separator: ", ")
    }
}

extension View {
    /// Marks the row whose page is open beside the list.
    public func selectedRow(_ selected: Bool) -> some View {
        listRowBackground(selected ? SelectedRow() : nil)
    }
}

private struct SelectedRow: View {
    @Environment(\.flowCard) private var fill

    var body: some View { Rectangle().fill(fill).overlay(Rectangle().fill(.tint.opacity(0.14))) }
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
                    Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle())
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
