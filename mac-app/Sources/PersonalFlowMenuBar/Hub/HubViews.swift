import AppKit
import PersonalFlowContracts
import PersonalFlowCore
import SwiftUI

@MainActor
final class HubWindowController: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    var onSectionShown: ((HubModel.Section) -> Void)?
    private let model: HubModel

    init(model: HubModel) {
        self.model = model
        super.init()
    }

    func show() {
        model.willShow()
        if let window {
            NSApp.setActivationPolicy(.regular)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.title = "Personal Flow"
        win.titlebarAppearsTransparent = true
        win.minSize = NSSize(width: 820, height: 560)
        win.center()
        win.delegate = self
        win.contentView = NSHostingView(rootView: HubRootView(model: model, onSectionShown: onSectionShown))
        self.window = win

        NSApp.setActivationPolicy(.regular)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        model.didClose()
        NSApp.setActivationPolicy(.accessory)
    }
}

struct HubRootView: View {
    @Bindable var model: HubModel
    let onSectionShown: ((HubModel.Section) -> Void)?

    var body: some View {
        NavigationSplitView {
            HubSidebar(model: model)
                .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 230)
        } detail: {
            Group {
                switch model.selectedSection {
                case .home: HomeHubView(model: model)
                case .records: RecordsHubView(model: model, records: model.records)
                case .library: LibraryHubView(model: model)
                case .insights: FlowInsightsView(model: model.insights, waiting: model.records.attention.count) { model.showAttention() }
                case .settings: SettingsHubView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Material on the sidebar only. What is read and typed sits on a plain background.
            .background(Color(nsColor: .textBackgroundColor))
            .onChange(of: model.selectedSection, initial: true) { _, section in onSectionShown?(section) }
        }
        .flowTint()
        .safeAreaInset(edge: .bottom, spacing: 0) { HubNotices(model: model) }
        .sheet(isPresented: $model.recordingMeeting, onDismiss: {
            model.proposedMeetingTitle = ""
            Task { await model.records.reloadMeetings() }
        }) {
            if let capture = model.meetingCapture {
                MacMeetingCapturePanel(capture: capture, title: model.proposedMeetingTitle)
                    .interactiveDismissDisabled(capture.isRecording)
            }
        }
        .alert(model.records.problem ?? "", isPresented: Binding(
            get: { model.records.problem != nil }, set: { if !$0 { model.records.problem = nil } }
        )) {
            Button("OK", role: .cancel) {}
        }
    }
}

// MARK: - Sidebar

/// The five places, with the kinds of record and the parts of the library one click away.
private struct HubSidebar: View {
    @Bindable var model: HubModel

    private enum Item: Hashable {
        case place(HubModel.Section)
        case records(RecordFilter)
        case library(HubModel.LibraryPage)
    }

    private var selection: Binding<Item?> {
        Binding(get: {
            switch model.selectedSection {
            case .records: model.records.filter == .all ? .place(.records) : .records(model.records.filter)
            case .library: .library(model.libraryPage)
            case let place: .place(place)
            }
        }, set: { item in
            switch item {
            case .place(.records): show(.all)
            // Library opens on the part that was open last.
            case .place(let place): model.selectedSection = place
            case .records(let filter): show(filter)
            case .library(let page):
                model.libraryPage = page
                model.selectedSection = .library
            case nil: break
            }
        })
    }

    /// Keeps the open record and the search, unlike a link, which starts from the top.
    private func show(_ filter: RecordFilter) {
        model.records.filter = filter
        model.selectedSection = .records
    }

    var body: some View {
        List(selection: selection) {
            place(.home)
            place(.records)
            ForEach([RecordFilter.notes, .dictations, .meetings]) { part($0.rawValue, .records($0)) }
            place(.library)
            ForEach(HubModel.LibraryPage.allCases) { part($0.rawValue, .library($0)) }
            place(.insights)
            place(.settings)
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            Text(model.statusLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .accessibilityLabel("Status: \(model.statusLine)")
        }
    }

    private func place(_ section: HubModel.Section) -> some View {
        Label(section.rawValue, systemImage: section.icon).tag(Item.place(section))
    }

    private func part(_ name: String, _ item: Item) -> some View {
        Text(name).foregroundStyle(.secondary).padding(.leading, 28).tag(item)
    }
}

// MARK: - Notices

/// A failure stays until it is dismissed. A confirmation clears itself.
private struct HubNotices: View {
    @Bindable var model: HubModel

    var body: some View {
        VStack(spacing: 0) {
            if let deleted = model.records.pendingDelete {
                line(deleted.message, symbol: "trash", button: "Undo") { model.records.undoDelete() }
                    .id(deleted.id) // A second delete says the same words, and is spoken all the same.
            }
            if let problem = model.statusBanner {
                line(problem, symbol: "exclamationmark.circle", style: AnyShapeStyle(FlowTheme.attention), button: "Dismiss") {
                    model.statusBanner = nil
                }
            } else if let toast = model.toast {
                line(toast, symbol: "checkmark.circle", button: nil) {}
                    .task(id: toast) {
                        do { try await Task.sleep(for: .seconds(4)) } catch { return }
                        model.toast = nil
                    }
            }
        }
    }

    /// Spoken by VoiceOver too, because these come and go by themselves.
    private func line(_ text: String, symbol: String, style: AnyShapeStyle = AnyShapeStyle(.tint), button: String?,
                      action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(style).accessibilityHidden(true)
            Text(text).font(.callout)
            Spacer(minLength: 8)
            if let button { Button(button, action: action).buttonStyle(.borderless) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.regularMaterial)
        .task(id: text) {
            let hint = button == "Undo" ? ". Undo is at the bottom of the window." : ""
            AccessibilityNotification.Announcement(text + hint).post()
        }
    }
}

// MARK: - Home

/// Record, fix what needs fixing, and find what was said last.
private struct HomeHubView: View {
    @Bindable var model: HubModel

    var body: some View {
        GeometryReader { space in
            // The week stands beside the list when there is room, and under it when there is not.
            let wide = space.size.width >= 720
            ScrollView {
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 20) {
                        capture
                        if !model.isPreview { UpcomingMeetingRow { model.startMeeting(title: $0) } }
                        attention
                        recent
                        if !wide { week }
                    }
                    .frame(maxWidth: 600, alignment: .leading)
                    if wide { week.frame(width: 210) }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: model.records.historyRevision) { await model.insights.load() }
        .task { await model.records.reloadMeetings() }
    }

    private var capture: some View {
        HStack(spacing: 14) {
            Button { model.onRecordQuickNote?() } label: {
                Label("Quick Note", systemImage: "waveform").fontWeight(.semibold).lineLimit(1).fixedSize()
            }
            .flowProminent()
            .controlSize(.large)
            Text("Hold \(Text(model.bindings.dictate.displayName).fontWeight(.semibold)) to dictate · \(Text(model.bindings.commandAndPaste.displayName).fontWeight(.semibold)) to edit by voice")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var attention: some View {
        let items = model.attention
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                heading("Needs attention")
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(FlowTheme.attention).accessibilityHidden(true)
                        Text(item.text).frame(maxWidth: .infinity, alignment: .leading)
                        if let button = item.button, let fix = item.fix {
                            let busy = isBusy(fix)
                            Button(busy ? "Working…" : button) { model.act(fix) }.disabled(busy).fixedSize()
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(FlowTheme.attention.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func isBusy(_ fix: HubAttention.Fix) -> Bool {
        switch fix {
        case .retry(let id): model.records.retryingIDs.contains(id)
        case .sync: model.isSyncing
        default: false
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 4) {
            heading("Recent")
            let items = model.records.recent
            if items.isEmpty {
                Text("Nothing yet. Hold \(model.bindings.dictate.displayName) anywhere to dictate, or record a Quick Note.")
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            ForEach(items) { record in
                RecordRow(record, open: { model.open(record) }, copy: model.copyText,
                          retry: { item in Task { await model.records.retry(item) } })
                Divider()
            }
        }
    }

    @ViewBuilder private var week: some View {
        if model.insights.current != nil {
            VStack(alignment: .leading, spacing: 8) {
                heading(model.insights.days == 7 ? "This week" : "Last \(model.insights.days) days")
                InsightsNumbers(model: model.insights)
                Button("Open Insights") { model.selectedSection = .insights }.buttonStyle(.borderless).foregroundStyle(.tint)
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }
}
