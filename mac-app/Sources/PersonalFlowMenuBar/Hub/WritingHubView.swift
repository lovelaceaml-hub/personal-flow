import AppKit
import PersonalFlowContracts
import PersonalFlowCore
import SwiftUI
import UniformTypeIdentifiers

struct WritingHubView: View {
    @Bindable var model: HubModel
    @State private var profile = WritingProfile()
    @State private var appID: String?
    @State private var appName = "All apps"
    @State private var inherits = false
    @State private var toneID = ""
    @State private var deleting: TransformSpec?
    @State private var editing: TransformSpec?
    @State private var name = ""
    @State private var instruction = ""
    @State private var expanding = false
    @State private var error: String?

    private var db: FlowDatabase { model.coordinator.database }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Writing").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label(appName, systemImage: appID == nil ? "globe" : "app")
                                .font(.headline)
                            Spacer()
                            Menu("App Settings") {
                                Button("Choose App…", action: chooseApp)
                                ForEach(model.appMappings) { mapping in
                                    Button(mapping.appName) {
                                        appID = mapping.bundleID
                                        appName = mapping.appName
                                        load()
                                    }
                                }
                            }
                            if appID != nil {
                                Button("All Apps") { appID = nil; appName = "All apps"; load() }
                            }
                        }
                        if appID != nil {
                            Toggle("Use global writing settings", isOn: $inherits)
                                .onChange(of: inherits) { _, _ in
                                    if inherits { profile = db.resolveWritingProfile(forBundleID: nil) }
                                }
                        }
                        Picker("Cleanup", selection: $profile.strength) {
                            Text(CleanupStrength.legacy.displayName).tag(CleanupStrength.legacy)
                            Text("Verbatim").tag(CleanupStrength.verbatim)
                            Text("Light cleanup").tag(CleanupStrength.light)
                            Text("Concise").tag(CleanupStrength.concise)
                        }
                        .disabled(appID != nil && inherits)
                        Toggle("Smart formatting and lists", isOn: $profile.smartFormatting)
                            .disabled((appID != nil && inherits) || profile.strength == .verbatim)
                            .help("Use spoken list items and paragraph breaks when dictating.")
                        Toggle("Structure prompts", isOn: $profile.structurePrompts)
                            .disabled(appID != nil && inherits)
                        if let appID {
                            Picker("Automatic tone", selection: Binding(
                                get: { toneID },
                                set: { value in
                                    toneID = value
                                    if !value.isEmpty {
                                        model.saveAppMapping(bundleID: appID, appName: appName, toneID: value)
                                    } else if let mapping = model.appMappings.first(where: { $0.bundleID == appID }) {
                                        model.deleteAppMapping(mapping)
                                    }
                                }
                            )) {
                                Text("Default").tag("")
                                ForEach(model.tones) { tone in Text(tone.name).tag(tone.id) }
                            }
                        }
                        HStack {
                            Spacer()
                            Button("Save Writing Settings", action: saveProfile)
                                .flowProminent()
                        }
                    }
                    .padding(8)
                } label: {
                    Text("Writing cleanup").font(.headline)
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Selection transform shortcut", selection: Binding(
                            get: { model.transformShortcut },
                            set: { model.onTransformShortcutChange?($0) }
                        )) {
                            ForEach(TransformShortcutPreference.allCases, id: \.self) { shortcut in
                                Text(shortcut.title).tag(shortcut)
                            }
                        }
                        .disabled(model.hotkeysPaused)
                        Text(model.transformShortcutStatus)
                            .font(.caption).foregroundStyle(.secondary)
                        Text("Select text in your target app, then use the shortcut or the menu bar action.")
                            .font(.caption).foregroundStyle(.secondary)
                        Divider()
                        ForEach(model.transforms) { spec in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(spec.name).font(.headline)
                                    Text(spec.instruction).font(.callout).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Edit") { beginEdit(spec) }
                                Button(role: .destructive) { deleting = spec } label: { Image(systemName: "trash") }
                                    .accessibilityLabel("Delete \(spec.name)")
                            }
                        }
                        HStack {
                            Button("New Transform") { beginEdit(nil) }
                            Menu("Add Preset") {
                                ForEach(WritingTransformPreset.allCases, id: \.self) { preset in
                                    Button(preset.spec.name) {
                                    beginEdit(model.transforms.first(where: { $0.id == preset.spec.id }) ?? preset.spec)
                                }
                                }
                            }
                        }
                    }
                    .padding(8)
                } label: {
                    Text("Transforms").font(.headline)
                }
                if let error { Text(error).foregroundStyle(FlowTheme.failure) }
            }
            .padding(24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear { load() }
        .confirmationDialog("Delete this transform?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { spec in
            Button("Delete \(spec.name)", role: .destructive) { model.deleteTransform(spec) }
        }
        .sheet(item: $editing) { spec in
            VStack(alignment: .leading, spacing: 12) {
                Text("Edit transform").font(.title2.bold())
                TextField("Name", text: $name)
                Text("Instruction").font(.headline)
                TextEditor(text: $instruction).frame(minHeight: 130)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(.quaternary))
                Toggle("May expand text", isOn: $expanding)
                HStack {
                    Spacer()
                    Button("Cancel") { editing = nil }.keyboardShortcut(.cancelAction)
                    Button("Save") {
                        var next = spec
                        next.name = name
                        next.instruction = instruction
                        next.isExpanding = expanding
                        if model.saveTransform(next) { editing = nil }
                    }
                    .flowProminent()
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 440)
        }
    }

    private func load() {
        profile = db.resolveWritingProfile(forBundleID: appID)
        inherits = appID.map { db.writingProfileOverride(forBundleID: $0) == nil } ?? false
        toneID = model.appMappings.first(where: { $0.bundleID == appID })?.toneID ?? ""
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
        appID = id
        appName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        load()
    }

    private func saveProfile() {
        do {
            try db.setWritingProfile(inherits && appID != nil ? nil : profile, forBundleID: appID)
            model.coordinator.triggerBackgroundSync()
            error = nil
            model.statusBanner = "Writing settings saved."
        } catch { self.error = error.localizedDescription }
    }

    private func beginEdit(_ spec: TransformSpec?) {
        let value = spec ?? TransformSpec(name: "", instruction: "")
        name = value.name
        instruction = value.instruction
        expanding = value.isExpanding
        editing = value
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
