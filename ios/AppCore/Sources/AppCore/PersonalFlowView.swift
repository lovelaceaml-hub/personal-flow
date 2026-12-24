#if os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

public struct PersonalFlowView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var host: SessionHost

    public init(host: SessionHost) {
        self.host = host
        // Equal widths cut off "Dictations" on a narrow page.
        UISegmentedControl.appearance().apportionsSegmentWidthsByContent = true
    }

    public var body: some View {
        TabView(selection: $host.selectedTab) {
            Tab("Home", systemImage: "waveform", value: AppTab.home) { HomeTab(host: host) }
            Tab("Records", systemImage: "tray", value: AppTab.records) { RecordsTab(host: host, records: host.records) }
            Tab("Library", systemImage: "character.book.closed", value: AppTab.library) { LibraryTab(host: host) }
            Tab("Insights", systemImage: "chart.bar", value: AppTab.insights) { InsightsTab(host: host) }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) { SettingsTab(host: host) }
        }
        .overlay { if host.isDictating { ContinuousDictationPage(host: host) } }
        .flowTint()
        .problemAlert(Binding(get: { host.records.problem }, set: { host.records.problem = $0 }))
        // SessionHost already loaded the initial state. Refresh on later returns to the app.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: host.becameActive()
            case .background: host.wentToBackground()
            default: break
            }
        }
    }
}

private struct InsightsTab: View {
    let host: SessionHost

    var body: some View {
        Panes(host: host) { arrangement in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    InsightsOverview(model: host.insights)
                    if arrangement == .single { details }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Insights")
            .refreshable { await host.insights.load() }
        } main: { _ in
            ScrollView { details.padding(16) }
                .background(Color(.systemGroupedBackground))
        }
        .onChange(of: host.records.historyRevision) { Task { await host.insights.load() } }
    }

    private var details: some View {
        InsightsDetails(model: host.insights, waiting: host.records.attention.count) { host.showAttention() }
    }
}

extension View {
    /// Explains why an action did not work, on the page where it was tapped.
    func problemAlert(_ problem: Binding<String?>) -> some View {
        alert(problem.wrappedValue ?? "", isPresented: Binding(
            get: { problem.wrappedValue != nil },
            set: { if !$0 { problem.wrappedValue = nil } }
        )) {
            Button("OK", role: .cancel) {}
        }
    }
}
#endif
