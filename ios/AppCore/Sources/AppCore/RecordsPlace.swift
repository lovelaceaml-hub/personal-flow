#if os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

/// A place for one kind of record: a list with its search, and the open one over or beside it.
struct RecordsPlace<Top: View, Bottom: View, Empty: View>: View {
    let host: SessionHost
    @Bindable var records: RecordsModel
    let kind: RecordFilter
    let title: String
    /// Meetings ask first. Everything else goes at once and can come back.
    var delete: ((FlowRecord) -> Void)?
    /// What + does, and what it is called.
    var add: (name: String, action: () -> Void)?
    /// Above the records, in the same list.
    @ViewBuilder let top: (PaneArrangement) -> Top
    /// Over the end of the list.
    @ViewBuilder let bottom: Bottom
    @ViewBuilder let empty: Empty

    private var rows: [FlowRecord] { records.rows(in: kind) }
    private var query: String { records.query(in: kind) }

    var body: some View {
        Panes(host: host, showsMain: Binding(
            get: { records.isOpen(in: kind) },
            set: { if !$0, records.filter == kind { records.close() } }
        )) { arrangement in
            list(arrangement)
        } main: { arrangement in
            Lingering(value: records.page(in: kind), isOn: arrangement == .single || records.isOpen(in: kind)) { page in
                RecordDetailView(model: records, page: page, config: host.config)
                    // A record names itself on its page.
                    .navigationTitle(page == .ask ? "Meetings" : "")
            }
        }
    }

    private func list(_ arrangement: PaneArrangement) -> some View {
        // The copy button brings its own room.
        let insets = EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: arrangement == .single ? 8 : 16)
        let search = Binding(get: { query }, set: { if records.filter == kind { records.query = $0 } })
        return List {
            top(arrangement)
            Section {
                ForEach(rows) { record in
                    RecordRow(record, showsCopy: arrangement == .single, isRetrying: isRetrying(record),
                              open: { open(record.id) }, copy: host.copyText, retry: { item in Task { await records.retry(item) } }) {
                        RecordMenu(model: records, record: record, delete: remove)
                    }
                    .listRowInsets(insets)
                    .selectedRow(records.selection == record.id && arrangement != .single)
                    .swipeActions(edge: .leading) {
                        if let text = record.copyText {
                            Button("Copy", systemImage: "doc.on.doc") { host.copyText(text) }.tint(FlowTheme.swipe)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        // One that asks first must not slide away as if it were gone.
                        Button("Delete", systemImage: "trash", role: delete == nil ? .destructive : nil) { remove(record) }
                            .tint(FlowTheme.deleteSwipe)
                    }
                }
            }
            if kind == .dictations, records.filter == kind, records.hasMore, query.isEmpty, !records.showsAttention {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .onAppear { records.loadMore() }
                    .id(records.history.count) // A new one each time, so it loads again when it is reached again.
            }
            if rows.isEmpty { nothing.frame(maxWidth: .infinity).listRowBackground(Color.clear) }
        }
        .paneList()
        .scrollDismissesKeyboard(.immediately)
        .safeAreaBar(edge: .top) { ListHeader(search: search) { EmptyView() } }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottom }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .sideMenuButton(host)
        .toolbar {
            if let add {
                ToolbarItem(placement: .topBarTrailing) { Button(add.name, systemImage: "plus", action: add.action) }
            }
        }
        .refreshable {
            await records.reloadMeetings()
            await host.syncNow()
        }
    }

    @ViewBuilder private var nothing: some View {
        if query.isEmpty {
            empty
        } else if !records.isSearching {
            ContentUnavailableView.search(text: query)
        }
    }

    private func open(_ id: FlowRecord.ID) {
        UIApplication.endTyping()
        records.open(id)
    }

    private func isRetrying(_ record: FlowRecord) -> Bool {
        if case .dictation(let item) = record { records.retryingIDs.contains(item.id) } else { false }
    }

    private func remove(_ record: FlowRecord) {
        if let delete { delete(record) } else { records.delete(record) }
    }
}
#endif
