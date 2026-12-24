#if os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

/// Record, fix what needs fixing, and find what was said last.
struct HomeTab: View {
    @Environment(\.openURL) private var openURL
    let host: SessionHost

    private var attention: [HomeAttention] {
        HomeAttention.items(.init(
            keysUnavailable: host.keysUnavailable,
            canTranscribe: host.config.hasAnyTranscriptionKey,
            microphoneDenied: host.microphone == .denied,
            keyboardConnected: host.appGroup.isUsable,
            syncError: host.syncError,
            appExpires: host.profileExpiresAt,
            waiting: host.records.attention
        ))
    }

    var body: some View {
        Panes(host: host) { arrangement in
            List {
                Section {
                    Button {
                        Task { await host.startQuickNote() }
                    } label: {
                        Label("Quick Note", systemImage: "waveform")
                            .fontWeight(.semibold)
                            .lineLimit(1)
                            // Any larger and the main action would no longer fit on its line.
                            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .flowProminent()
                    .disabled(host.activity == .recording)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    NoteStyleMenu(host: host)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                if !attention.isEmpty {
                    Section("Needs attention") {
                        ForEach(attention) { AttentionRow(item: $0, isBusy: isBusy($0), act: act) }
                    }
                }
                if arrangement == .single {
                    recent
                    digest
                }
            }
            .paneList()
            .navigationTitle("Home")
            .refreshable { await host.syncNow() }
        } main: { _ in
            List {
                recent
                digest
            }
            .paneList()
            .refreshable { await host.syncNow() }
        }
        .task(id: host.records.historyRevision) { await host.insights.load() }
        .task { await host.records.reloadMeetings() }
    }

    private var recent: some View {
        Section("Recent") {
            let items = host.records.recent
            if items.isEmpty {
                Text("Nothing yet. Tap the waveform on the Personal Flow keyboard, or record a Quick Note.")
                    .foregroundStyle(.secondary)
            }
            ForEach(items) { record in
                RecordRow(record, isRetrying: false, open: { host.open(record) }, copy: host.copyText,
                          retry: { item in Task { await host.records.retry(item) } })
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 8))
            }
        }
    }

    @ViewBuilder private var digest: some View {
        if let text = host.insights.digest {
            Section {
                Button { host.selectedTab = .insights } label: {
                    HStack {
                        Text(text).foregroundStyle(Color.primary)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Opens Insights")
            }
        }
    }

    private func isBusy(_ item: HomeAttention) -> Bool {
        switch item.fix {
        case .retry(let id): host.records.retryingIDs.contains(id)
        case .sync: host.isSyncing
        default: false
        }
    }

    private func act(_ fix: HomeAttention.Fix) {
        switch fix {
        case .settings(let page):
            host.settingsPage = page
            host.selectedTab = .settings
        case .microphone:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .sync: Task { await host.syncNow() }
        case .retry(let id):
            if let item = host.records.attention.first(where: { $0.id == id }) { Task { await host.records.retry(item) } }
        case .showRecordings: host.showAttention()
        }
    }
}

/// How the Quick Note is written. Quiet, so Quick Note stays the one main button.
private struct NoteStyleMenu: View {
    let host: SessionHost

    private var makeDefault: (() -> Void)? { host.noteStyleIsDefault ? nil : { host.alwaysUseNoteStyle() } }

    var body: some View {
        Menu {
            StyleMenuItems(styles: host.noteStyles, selected: host.noteStyle.id, pick: { host.pickNoteStyle($0) }, makeDefault: makeDefault)
        } label: {
            HStack(spacing: 6) {
                Text("Style: \(host.noteStyle.name)").lineLimit(1).minimumScaleFactor(0.6)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.large)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Quick Note style, \(host.noteStyle.name)")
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
            Label {
                Text(item.text).font(.subheadline)
            } icon: {
                Image(systemName: "exclamationmark.circle").foregroundStyle(FlowTheme.attention)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
