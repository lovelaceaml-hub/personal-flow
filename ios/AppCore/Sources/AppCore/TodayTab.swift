#if os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

/// Everything dictated, newest first, with what needs fixing above it.
struct TodayTab: View {
    @Environment(\.openURL) private var openURL
    let host: SessionHost
    let records: RecordsModel
    /// A closed Duo is this low, and so is an open one on its side.
    private static let lowScreen: CGFloat = 700
    @State private var isLow = false
    @State private var showsAll = false

    private var attention: [HomeAttention] {
        HomeAttention.items(.init(
            keysUnavailable: host.keysUnavailable,
            canTranscribe: host.config.hasAnyTranscriptionKey,
            isFamilyPhone: host.isFamilyPhone,
            microphoneDenied: host.microphone == .denied,
            keyboardConnected: host.appGroup.isUsable,
            syncError: host.syncError,
            appExpires: host.profileExpiresAt,
            waiting: records.attention
        ))
    }

    var body: some View {
        RecordsPlace(host: host, records: records, kind: .dictations, title: "Today") { arrangement in
            if records.showsAttention {
                HStack {
                    Text("Needs attention").font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    Button("Show all") { records.showEverything() }.buttonStyle(.borderless).frame(minHeight: 44)
                }
            } else if records.query(in: .dictations).isEmpty {
                digest
                attentionSection(isLow: isLow || arrangement.isLow)
            }
        } bottom: {
            QuickNoteButton(host: host)
        } empty: {
            ContentUnavailableView("Nothing dictated yet", systemImage: "waveform",
                                   description: Text("Tap the waveform on the Personal Flow keyboard, or the microphone here."))
        }
        .background {
            // The whole screen, so typing in the search changes nothing.
            Color.clear.ignoresSafeArea().onGeometryChange(for: Bool.self) { $0.size.height < Self.lowScreen } action: { isLow = $0 }
        }
        .task(id: records.historyRevision) { await host.insights.load() }
    }

    /// Each with its button. On a low screen more than one becomes a single row that opens, to leave room for the dictations.
    @ViewBuilder private func attentionSection(isLow: Bool) -> some View {
        let items = attention
        let rows = ForEach(items) { AttentionRow(item: $0, isBusy: isBusy($0), act: act) }
        if isLow, items.count > 1 {
            Section {
                DisclosureGroup(isExpanded: $showsAll) { rows } label: {
                    AttentionLabel(text: "\(items.count) things need attention").frame(minHeight: 28)
                }
            }
        } else if isLow, !items.isEmpty {
            Section { rows }
        } else if !items.isEmpty {
            Section("Needs attention") { rows }
        }
    }

    /// One small line of numbers.
    @ViewBuilder private var digest: some View {
        if let text = host.insights.digest {
            Button { host.go(to: .side(.insights)) } label: {
                HStack(spacing: 6) {
                    Text(text)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).accessibilityHidden(true)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            .accessibilityHint("Opens Insights")
        }
    }

    private func isBusy(_ item: HomeAttention) -> Bool {
        switch item.fix {
        case .retry(let id): records.retryingIDs.contains(id)
        case .sync: host.isSyncing
        default: false
        }
    }

    private func act(_ fix: HomeAttention.Fix) {
        switch fix {
        case .settings(let page): host.openSettings(page)
        case .microphone:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .sync: Task { await host.syncNow() }
        case .retry(let id):
            if let item = records.attention.first(where: { $0.id == id }) { Task { await records.retry(item) } }
        case .showRecordings: host.showAttention()
        }
    }
}

/// Starts a Quick Note, with the style it is written in beside it. While one is recorded, the bar has both.
struct QuickNoteButton: View {
    let host: SessionHost

    var body: some View {
        if host.activity != .recording {
            RoundRecordButton(label: "Record Quick Note") { Task { await host.startQuickNote() } }
                // Beside the button, which stays in the middle.
                .overlay(alignment: .trailing) { NoteStyleMenu(host: host).alignmentGuide(.trailing) { $0[.leading] - 12 } }
                .padding(.vertical, 8)
        }
    }
}

/// How the Quick Note is written, behind the same wand as on the keyboard.
struct NoteStyleMenu: View {
    let host: SessionHost

    private var makeDefault: (() -> Void)? { host.noteStyleIsDefault ? nil : { host.alwaysUseNoteStyle() } }

    var body: some View {
        Menu {
            StyleMenuItems(styles: host.noteStyles, selected: host.noteStyle.id, pick: { host.pickNoteStyle($0) }, makeDefault: makeDefault)
        } label: {
            Image(systemName: "wand.and.sparkles")
                .font(.body.weight(.medium))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 44, height: 44)
                .background(Color(.secondarySystemGroupedBackground), in: Circle())
                .overlay { Circle().strokeBorder(Color(.separator), lineWidth: 0.5) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .accessibilityLabel("Quick Note style, \(host.noteStyle.name)")
    }
}

private struct AttentionLabel: View {
    let text: String

    var body: some View {
        Label {
            Text(text).font(.subheadline)
        } icon: {
            Image(systemName: "exclamationmark.circle").foregroundStyle(FlowTheme.attention)
        }
    }
}

private struct AttentionRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: HomeAttention
    let isBusy: Bool
    let act: (HomeAttention.Fix) -> Void

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            AttentionLabel(text: item.text).frame(maxWidth: .infinity, alignment: .leading)
            if let button = item.button, let fix = item.fix {
                Button { act(fix) } label: {
                    if isBusy { ProgressView().controlSize(.small) } else { Text(button).frame(minHeight: 28) }
                }
                .buttonStyle(.bordered)
                .disabled(isBusy)
                .fixedSize()
            }
        }
    }
}
#endif
