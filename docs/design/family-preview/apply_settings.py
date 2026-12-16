#!/usr/bin/env python3
"""Overlay the companion Settings review on a disposable family archive export."""

import argparse
import hashlib
from pathlib import Path
import tempfile


APP_CORE = Path("ios/AppCore/Sources/AppCore")
FAMILY_VIEW_SHA256 = "121bdbc664951518597e075e573273c925c2e79be3fa05ea3a452bd727364687"

FAMILY_SETTINGS = r'''
private struct SettingsIOSTab: View {
    @Bindable var host: SessionHost
    @State private var saveFailed = false

    private var route: FamilyStreamingRoute {
        guard let family = host.config.family else { return .unpaired }
        guard host.config.hasDeepgramKey else { return .unavailable }
        return family.isCloud ? .cloud : .home
    }

    var body: some View {
        FamilySettingsScreen(
            liveStreaming: Binding(
                get: { host.config.realtimeStreamingEnabled },
                set: { enabled in
                    guard route.isConfigured else { return }
                    var next = host.config
                    next.realtimeStreamingEnabled = enabled
                    host.saveConfig(next)
                    saveFailed = host.lastError != nil
                }
            ),
            route: route,
            idleTimeout: $host.idleTimeoutMinutes
        ) {
            KeyboardSetupView(sharedStorageAvailable: host.appGroup.isUsable)
        } microphone: {
            ScrollView {
                MicrophoneCheckView(begin: host.beginMicrophoneCheck, end: host.endMicrophoneCheck)
            }
            .navigationTitle("Microphone Check")
            .navigationBarTitleDisplayMode(.inline)
        } familyPanel: {
            FamilyLinkPanel(host: host)
        }
        .alert("Live transcription preference couldn’t be saved", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try again.")
        }
    }
}

private enum FamilyStreamingRoute: Equatable {
    case unpaired, unavailable, cloud, home

    var isConfigured: Bool { self == .cloud || self == .home }
}
'''

FAMILY_INPUTS = r'''    var route: FamilyStreamingRoute
    @Binding var idleTimeout: Int
    @ViewBuilder var keyboard: () -> Keyboard
    @ViewBuilder var microphone: () -> Microphone
    @ViewBuilder var familyPanel: () -> FamilyPanel

'''

FAMILY_STATUS = r'''    private var liveStatus: String {
        switch route {
        case .unpaired: "Family setup needed"
        case .unavailable: "Family streaming unavailable"
        case .cloud: liveStreaming ? "Configured for family cloud" : "Off"
        case .home: liveStreaming ? "Configured for home Wi-Fi" : "Off"
        }
    }

    private var liveDescription: String {
        switch route {
        case .unpaired: return "Scan a family code below to set up live transcription."
        case .unavailable: return "Check your family connection below."
        case .cloud, .home:
            return liveStreaming
                ? "Preview words while you speak when your family connection is available."
                : "Dictate as usual. Words appear after you stop recording."
        }
    }

'''

FAMILY_FIXTURE = r'''
#if DEBUG && targetEnvironment(simulator)
/// In-memory review of the shared layout. The family panel below uses fictional state.
@MainActor
public enum SettingsDesignFixture {
    public static func makeViewController(
        liveStreaming: Bool = true,
        providerConfigured: Bool = true,
        colorScheme: ColorScheme = .light,
        dynamicTypeSize: DynamicTypeSize = .large,
        isCloud: Bool = true,
        offlineReady: Bool = true
    ) -> UIViewController {
        let route: FamilyStreamingRoute = providerConfigured ? (isCloud ? .cloud : .home) : .unpaired
        let controller = UIHostingController(rootView: FamilySettingsFixture(
            liveStreaming: liveStreaming,
            route: route,
            offlineReady: offlineReady
        )
        .environment(\.colorScheme, colorScheme)
        .environment(\.dynamicTypeSize, dynamicTypeSize))
        controller.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        controller.preferredContentSize = CGSize(width: 375, height: 812)
        return controller
    }
}

private struct FamilySettingsFixture: View {
    @State var liveStreaming: Bool
    var route: FamilyStreamingRoute
    var offlineReady: Bool
    @State private var idleTimeout = 60

    var body: some View {
        TabView(selection: .constant("Settings")) {
            Color.clear.tabItem { Label("Home", systemImage: "waveform.circle.fill") }.tag("Home")
            Color.clear.tabItem { Label("Notes", systemImage: "note.text") }.tag("Notes")
            Color.clear.tabItem { Label("History", systemImage: "clock.arrow.circlepath") }.tag("History")
            Color.clear.tabItem { Label("Library", systemImage: "character.book.closed.fill") }.tag("Library")
            FamilySettingsScreen(
                liveStreaming: $liveStreaming,
                route: route,
                idleTimeout: $idleTimeout
            ) {
                KeyboardSetupView(sharedStorageAvailable: true)
            } microphone: {
                ContentUnavailableView("Microphone Check", systemImage: "waveform")
                    .navigationTitle("Microphone Check")
            } familyPanel: {
                Section("Family dictation") {
                    if route.isConfigured {
                        Label(route == .cloud ? "Dictation anywhere" : "Home Wi-Fi dictation",
                              systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Button("Check connection") {}.disabled(true)
                        Button("Disconnect this phone", role: .destructive) {}.disabled(true)
                    }
                    if route != .cloud {
                        Button("Scan family code", systemImage: "qrcode.viewfinder") {}.disabled(true)
                    }
                    if offlineReady {
                        Label("English offline backup enabled", systemImage: "iphone")
                    } else {
                        Button("Enable offline English dictation") {}.disabled(true)
                    }
                }
            }
            .tabItem { Label("Settings", systemImage: "gearshape.fill") }
            .tag("Settings")
        }
    }
}
#endif
'''


def once(source: str, needle: str, replacement: str) -> str:
    if source.count(needle) != 1:
        raise ValueError(f"Owner Settings layout changed at {needle.splitlines()[0]!r}")
    return source.replace(needle, replacement, 1)


def shared_layout(owner: str) -> str:
    _, screen_marker, layout = owner.partition("private struct SettingsScreen")
    layout, keys_marker, _ = layout.partition("private enum ProviderKey")
    if not screen_marker or not keys_marker:
        raise ValueError("Cannot locate the owner layout and keyboard setup")
    layout = "private struct FamilySettingsScreen" + layout
    layout = once(layout, "Providers: View", "FamilyPanel: View")
    binding_start = layout.index("    var provider: StreamingProvider?")
    accent_start = layout.index("    private var accent:", binding_start)
    layout = layout[:binding_start] + FAMILY_INPUTS + layout[accent_start:]
    status_start = layout.index("    private var liveStatus:")
    body_start = layout.index("    var body:", status_start)
    layout = layout[:status_start] + FAMILY_STATUS + layout[body_start:]
    connections_start = layout.index('                Section("Connections")')
    form_end = layout.index('            }\n            .navigationTitle("Settings")', connections_start)
    layout = layout[:connections_start] + "                familyPanel()\n" + layout[form_end:]
    layout = once(
        layout,
        '                    Toggle("Stream while recording", isOn: $liveStreaming)',
        '                    Toggle("Stream while recording", isOn: $liveStreaming)\n'
        '                        .disabled(!route.isConfigured)',
    )
    return once(layout, "liveStreaming && provider != nil", "liveStreaming && route.isConfigured")


def apply(family_root: Path, owner_settings: Path, with_library: bool) -> None:
    root = family_root.resolve(strict=True)
    if any((parent / ".git").exists() for parent in (root, *root.parents)):
        raise ValueError("Use a standalone git archive export outside a working tree")
    target = root / APP_CORE / "PersonalFlowView.swift"
    if target.resolve(strict=True) != target:
        raise ValueError("The family view path must stay inside the export without symlinks")
    if hashlib.sha256(target.read_bytes()).hexdigest() != FAMILY_VIEW_SHA256:
        raise ValueError("Expected the unchanged PersonalFlowView.swift from the family archive")
    if not target.with_name("FamilyLinkPanel.swift").is_file():
        raise ValueError("FamilyLinkPanel.swift is missing from the export")
    source = target.read_text(encoding="utf-8")
    prefix, marker, _ = source.partition("// MARK: - Settings\n")
    if not marker:
        raise ValueError("Could not find the archived Settings section")
    layout = shared_layout(owner_settings.read_text(encoding="utf-8"))
    replacement = prefix + marker + FAMILY_SETTINGS + "\n" + layout + FAMILY_FIXTURE + "#endif\n"
    if with_library:
        replacement, family_host, updated_host = overlay_library(root, owner_settings.parent, replacement)
        write_source(family_host, updated_host)
    write_source(target, replacement)


def overlay_library(root: Path, owner_core: Path, family_view: str) -> tuple[str, Path, str]:
    storage = root / "shared/PersonalFlowContracts/Sources/PersonalFlowContracts"
    database_sources = "\n".join(path.read_text(encoding="utf-8") for path in storage.glob("FlowDatabase*.swift"))
    if any(f"func {name}(" not in database_sources for name in ("saveLibraryWord", "removeLibraryEntry")):
        raise ValueError("Apply the shared library storage patch to the family export before --with-library")

    marker = "// MARK: - Library\n"
    settings_marker = "// MARK: - Settings\n"
    owner_view = (owner_core / "PersonalFlowView.swift").read_text(encoding="utf-8")
    _, _, library = owner_view.partition(marker)
    if not library.endswith("#endif\n"):
        raise ValueError("Cannot locate the owner Library view")
    family_start, _, old_library = family_view.partition(marker)
    _, _, family_settings = old_library.partition(settings_marker)
    if not family_settings:
        raise ValueError("Cannot locate the family Library view")

    host_path = root / APP_CORE / "SessionHost.swift"
    if host_path.resolve(strict=True) != host_path:
        raise ValueError("The family host path must stay inside the export without symlinks")
    owner_host = (owner_core / host_path.name).read_text(encoding="utf-8")
    family_host = host_path.read_text(encoding="utf-8")
    owner_start = owner_host.index("    func reloadVocabulary()")
    owner_end = owner_host.index("    func addSnippet(", owner_start)
    family_start_methods = family_host.index("    func addVocabulary(")
    family_end_methods = family_host.index("    func addSnippet(", family_start_methods)
    updated_host = (
        family_host[:family_start_methods]
        + owner_host[owner_start:owner_end]
        + family_host[family_end_methods:]
    )
    updated_view = family_start + marker + library.removesuffix("#endif\n") + settings_marker + family_settings
    return updated_view, host_path, updated_host


def write_source(target: Path, replacement: str) -> None:
    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=target.parent, delete=False
    ) as staged:
        staged_path = Path(staged.name)
        try:
            staged.write(replacement)
            staged.close()
            staged_path.chmod(target.stat().st_mode & 0o777)
            staged_path.replace(target)
        finally:
            staged_path.unlink(missing_ok=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("family_root", type=Path, help="disposable family git archive export")
    parser.add_argument(
        "--owner-settings",
        type=Path,
        default=Path(__file__).resolve().parents[3] / APP_CORE / "SettingsIOSTab.swift",
    )
    parser.add_argument(
        "--with-library",
        action="store_true",
        help="also port Library and its host methods after applying the shared storage APIs to the export",
    )
    args = parser.parse_args()
    try:
        apply(args.family_root, args.owner_settings, args.with_library)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
