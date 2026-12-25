#if os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

public struct PersonalFlowView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var host: SessionHost

    public init(host: SessionHost) {
        self.host = host
        // Equal widths cut off longer names on a narrow page.
        UISegmentedControl.appearance().apportionsSegmentWidthsByContent = true
    }

    public var body: some View {
        // The pages of the side menu lie over the places and are not sheets: a sheet cannot open while a
        // place shows one of its own, such as a meeting recording.
        ZStack {
            TabView(selection: Binding(get: { host.selectedTab }, set: { host.go(to: .tab($0)) })) {
                Tab("Notetaker", systemImage: "person.2.wave.2", value: AppTab.notetaker) { NotetakerTab(host: host, notetaker: host.notetaker) }
                Tab("Today", systemImage: "waveform", value: AppTab.today) { TodayTab(host: host, records: host.records) }
                Tab("My Voice", systemImage: "character.book.closed", value: AppTab.myVoice) { MyVoiceTab(host: host) }
                Tab("Scratchpad", systemImage: "note.text", value: AppTab.scratchpad) { ScratchpadTab(host: host, records: host.records) }
            }
            .accessibilityHidden(host.sidePage != nil || host.showsSideMenu)
            if let page = host.sidePage {
                Group {
                    switch page {
                    case .insights: InsightsPage(host: host)
                    case .settings: SettingsTab(host: host)
                    }
                }
                .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                .accessibilityAction(.escape) { host.closeSidePage() }
                .accessibilityHidden(host.showsSideMenu)
            }
            SideMenu(host: host)
        }
        .animation(.easeOut(duration: 0.25), value: host.sidePage)
        // Over every place, the side menu and its pages.
        .overlay { if host.isDictating { ContinuousDictationPage(host: host) } }
        .notetakerSheets(host.notetaker)
        #if DEBUG
        .task { await SamplePage.show(in: host) }
        #endif
        .flowTint()
        .problemAlert(Binding(get: { host.records.problem }, set: { host.records.problem = $0 }))
        // A dictation saved as a note opens the note, which lives in another place.
        .onChange(of: host.records.selection) { _, opened in host.follow(opened) }
        .task(id: scenePhase == .background) { if scenePhase != .background { await host.followKeyboard() } }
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

private struct InsightsPage: View {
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
            .navigationBarTitleDisplayMode(.inline)
            .sidePageBack(host)
            .refreshable { await host.insights.load() }
        } main: { _ in
            ScrollView { details.padding(16) }
                .background(Color(.systemGroupedBackground))
        }
        .task(id: host.records.historyRevision) { await host.insights.load() }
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
