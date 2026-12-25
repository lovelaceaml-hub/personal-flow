#if os(iOS)
import PersonalFlowContracts
import SwiftUI

/// One record under its day: its words, and below them when and from where. A tap on a dictation copies
/// it and says so for a moment. Its page opens from the arrow. Notes and meetings open with a tap.
struct DayRow<Menu: View>: View {
    let record: FlowRecord
    /// The day is not said above it, as in search results.
    let showsDay: Bool
    /// Nor that it is pinned.
    var showsPin = false
    let isRetrying: Bool
    let open: () -> Void
    let copy: (String) -> Void
    let retry: (HistoryItem) -> Void
    @ViewBuilder let menu: Menu
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var copies = 0
    @State private var showsCopied = false

    private var item: HistoryItem? { if case .dictation(let item) = record { item } else { nil } }
    /// A long title has two lines and its details are not cut, because they are all that tells one meeting from another.
    private var isMeeting: Bool { if case .meeting = record { true } else { false } }
    /// What a tap copies.
    private var copied: String? { item == nil ? nil : record.copyText }

    var body: some View {
        // Very large words get the whole width, with the buttons below them.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            Button(action: tap) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.title)
                        .fontWeight(record.isTitled ? .semibold : .regular)
                        .lineLimit(record.isTitled && !isMeeting && !typeSize.isAccessibilitySize ? 1 : 2)
                    below.font(.footnote).foregroundStyle(.secondary).lineLimit(isMeeting ? nil : typeSize.isAccessibilitySize ? 3 : 1)
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: FlowTheme.target, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { menu }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityHint(copied == nil ? "" : "Copies the text")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Open", open)
            if let item, item.needsRetry {
                Button { retry(item) } label: {
                    if isRetrying { ProgressView().controlSize(.small) } else { Text("Retry") }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isRetrying)
                .fixedSize()
                .padding(.leading, 12)
            }
            if item != nil { OpenArrow(label: "Open", action: open) }
        }
        .task(id: copies) {
            guard showsCopied else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            showsCopied = false
        }
        // The task starts again when the row comes back, and then nothing was copied.
        .onDisappear { showsCopied = false }
    }

    @ViewBuilder private var below: some View {
        if showsCopied {
            // A label in a list keeps a wide place for its icon.
            Text("\(Image(systemName: "checkmark")) Copied").foregroundStyle(.tint)
        } else if let badge = item?.badge {
            // The line is secondary already. Said again here, it would make the word too pale to read.
            Text("\(item?.needsAttention == true ? Text(badge).foregroundStyle(FlowTheme.attention) : Text(badge)) · \(facts)")
        } else {
            Text(facts)
        }
    }

    private var facts: String {
        let time = showsDay ? FlowWords.moment(record.date) : record.date.formatted(date: .omitted, time: .shortened)
        let pin: String? = if showsPin, case .note(let note) = record, note.pinned { "Pinned" } else { nil }
        return [pin, time, item == nil ? nil : record.sourceLabel, record.detail].compactMap(\.self).joined(separator: " · ")
    }

    private var spoken: String {
        var parts = [record.title, record.detail, item?.badge, item == nil ? nil : record.sourceLabel].compactMap(\.self)
        if case .note(let note) = record, note.pinned { parts.append("Pinned") }
        parts.append(FlowWords.moment(record.date))
        return parts.joined(separator: ", ")
    }

    private func tap() {
        guard let copied else { return open() }
        copy(copied)
        copies += 1
        showsCopied = true
        AccessibilityNotification.Announcement("Copied").post()
    }
}
#endif
