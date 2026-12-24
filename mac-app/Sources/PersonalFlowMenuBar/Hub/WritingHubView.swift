import AppKit
import PersonalFlowContracts
import PersonalFlowCore
import SwiftUI
import UniformTypeIdentifiers

/// The styles, which one is used where, and how spoken layout is handled. Changes save themselves.
struct WritingHubView: View {
    @Bindable var model: HubModel
    @State private var draft: StyleDraft?
    @State private var app: (id: String, name: String)?
    @State private var changes = 0

    private var db: FlowDatabase { model.coordinator.database }
    /// Fn and mouse buttons have no single tap.
    private var tapHint: String {
        model.bindings.commandAndPaste.canBeTapped ? "tap \(model.bindings.commandAndPaste.displayName) once, or " : ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LibraryHeader(title: "Writing") {
                Button("Add Style") { draft = .new() }
            }
            List {
                usage
                StyleSections(model: model.records, styles: model.shownStyles, delete: model.records.delete) { style in
                    draft = model.records.styleDrafts[style.id] ?? StyleDraft(style)
                }
                Section("Clean up or rewrite selected text") {
                    choice("Shortcut", Binding(
                        get: { model.transformShortcut },
                        set: { model.onTransformShortcutChange?($0) }
                    )) {
                        ForEach(TransformShortcutPreference.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .disabled(model.hotkeysPaused)
                    Text("\(model.transformShortcutStatus). Select text in any app, then \(tapHint)use the shortcut or the menu bar.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
        .onAppear { model.reloadLibrary() }
        .sheet(isPresented: Binding(get: { draft != nil }, set: { if !$0 { draft = nil } })) {
            if let shown = draft {
                StyleEditorView(draft: Binding(get: { draft ?? shown }, set: { if draft != nil { draft = $0 } }),
                                saved: model.shownStyles.first { $0.id == shown.original.id }, save: model.saveStyle,
                                delete: { style in
                                    // The edit waits with the delete, so Undo brings it back too.
                                    model.records.styleDrafts[style.id] = draft?.isChanged == true ? draft : nil
                                    model.records.delete(style)
                                    draft = nil
                                },
                                close: {
                                    model.records.styleDrafts[shown.original.id] = nil
                                    draft = nil
                                })
                    .formStyle(.grouped)
                    .frame(width: 480, height: 600)
            }
        }
    }

    // MARK: Which style, and how layout is handled

    @ViewBuilder private var usage: some View {
        let _ = changes // Reads the stored choices again after one changes here.
        let hasOwnLayout = app.map { db.writingProfileOverride(forBundleID: $0.id) != nil } ?? true
        Section("Use") {
            LabeledContent("Settings for") {
                Menu(app?.name ?? "All apps") {
                    Button("All apps") { app = nil }
                    Divider()
                    ForEach(model.appMappings) { mapping in
                        Button(mapping.appName) { app = (mapping.bundleID, mapping.appName) }
                    }
                    Divider()
                    Button("Choose App…", action: chooseApp)
                }
                .fixedSize()
            }
            if let app {
                choice("Style", appStyle(app)) {
                    Text("The usual style").tag("")
                    choices(current: appStyle(app).wrappedValue)
                }
                Toggle("Use the same formatting as other apps", isOn: Binding(get: { !hasOwnLayout }, set: { same in
                    change { if same { try $0.setWritingProfile(nil, forBundleID: app.id) } else { try $0.updateWritingProfile(forBundleID: app.id) { _ in } } }
                }))
            } else {
                choice("Usual style", Binding(get: { db.defaultStyleID(for: .mac) }, set: { id in
                    change { try $0.setDefaultStyle(id, for: .mac) }
                })) { choices(current: db.defaultStyleID(for: .mac)) }
            }
            Toggle("Smart formatting and lists", isOn: layout(\.smartFormatting))
                .disabled(!hasOwnLayout)
                .help("Say “new paragraph”, “bullet point” or “checklist item” while you dictate.")
            Toggle("Listen for “structure prompt:”", isOn: layout(\.structurePrompts))
                .disabled(!hasOwnLayout)
                .help("Say it first to write one dictation as an AI prompt.")
        }
    }

    /// A picker as wide as its words, at the end of its row like the menu above it.
    private func choice<Value: Hashable>(_ name: String, _ value: Binding<Value>, @ViewBuilder _ options: () -> some View) -> some View {
        LabeledContent(name) { Picker(name, selection: value, content: options).labelsHidden().fixedSize() }
    }

    private func choices(current: String) -> some View {
        ForEach(db.pickerStyles(current: current).filter { !model.records.isLeaving($0) || $0.id == current }) { Text($0.name).tag($0.id) }
    }

    /// The app's own style. One that shipped with the app list counts as Automatic, which suits it to the app.
    private func appStyle(_ app: (id: String, name: String)) -> Binding<String> {
        func stored() -> AppToneMapping? {
            db.listAppToneMappings().first { $0.bundleID.caseInsensitiveCompare(app.id) == .orderedSame }
        }
        return Binding(
            get: {
                let _ = changes
                guard let mapping = stored() else { return "" }
                let id = db.styleID(of: mapping)
                // One that is only for selected text by now is not used while speaking.
                return model.tones.contains { $0.id == id && $0.isForSpeaking } ? id : ""
            },
            set: { id in
                if !id.isEmpty {
                    model.saveAppMapping(bundleID: stored()?.bundleID ?? app.id, appName: app.name, toneID: id)
                } else if let mapping = stored() {
                    model.deleteAppMapping(mapping)
                }
                changes += 1
            }
        )
    }

    private func layout(_ key: WritableKeyPath<WritingProfile, Bool>) -> Binding<Bool> {
        Binding(get: { db.resolveWritingProfile(forBundleID: app?.id)[keyPath: key] }, set: { on in
            change { try $0.updateWritingProfile(forBundleID: app?.id) { $0[keyPath: key] = on } }
        })
    }

    private func change(_ change: (FlowDatabase) throws -> Void) {
        model.changeWriting(change)
        changes += 1
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
        app = (id, (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent)
    }
}

struct MeetingConnectionsView: View {
    let archive: MeetingArchive?
    @State private var meetings: [MeetingRecord] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading) {
            IntegrationSettingsView(meetings: meetings, profileID: MeetingArchive.defaultProfileID)
            if let error { Text(error).foregroundStyle(FlowTheme.failure) }
        }
        .task {
            guard let archive else { return }
            do { meetings = try await archive.records() }
            catch { self.error = error.localizedDescription }
        }
    }
}
