#if os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

extension View {
    /// The three lines at the top left of each place.
    func sideMenuButton(_ host: SessionHost, isShown: Bool = true) -> some View {
        toolbar {
            if isShown {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Menu", systemImage: "line.3.horizontal") {
                        UIApplication.endTyping()
                        host.showsSideMenu = true
                    }
                    .accessibilityHint("Insights and Settings")
                }
            }
        }
    }

    /// The way back from a page of the side menu to the place it was opened over.
    func sidePageBack(_ host: SessionHost) -> some View {
        toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Back", systemImage: "chevron.left") { host.closeSidePage() }
            }
        }
    }
}

/// Insights and Settings, over the place the person is in.
struct SideMenu: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let host: SessionHost
    @AccessibilityFocusState private var isFocused: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            if host.showsSideMenu {
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
                    .transition(.opacity)
                panel.transition(reduceMotion ? .opacity : .move(edge: .leading))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: host.showsSideMenu)
    }

    private var panel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Personal Flow").font(.headline).accessibilityAddTraits(.isHeader).accessibilityFocused($isFocused)
                    Spacer(minLength: 8)
                    Button("Close menu", systemImage: "xmark", action: close)
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .padding(.leading, 12)
                ForEach(SidePage.allCases, id: \.self) { page in
                    Button { host.go(to: .side(page)) } label: {
                        Label(page.rawValue, systemImage: page.symbol)
                            .foregroundStyle(Color.primary)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 280)
        .background { Color(.secondarySystemGroupedBackground).ignoresSafeArea() }
        .overlay(alignment: .trailing) { Color(.separator).frame(width: 0.5).ignoresSafeArea() }
        .gesture(DragGesture(minimumDistance: 20).onEnded { if $0.translation.width < -40 { close() } })
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .onAppear { isFocused = true }
    }

    private func close() { host.showsSideMenu = false }
}

private extension SidePage {
    var symbol: String {
        switch self {
        case .insights: "chart.bar"
        case .settings: "gearshape"
        }
    }
}

/// The one round button that starts recording, the same in every place that has one.
struct RoundRecordButton: View {
    let label: String
    var systemImage = "mic.fill"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title2.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(FlowTheme.onAccent)
                .frame(width: 60, height: 60)
                .background(FlowTheme.accent, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        .accessibilityLabel(label)
    }
}
#endif
