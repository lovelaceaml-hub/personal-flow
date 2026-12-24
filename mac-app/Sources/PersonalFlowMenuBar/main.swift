import AppKit
import PersonalFlowContracts

// Agent app: no Dock icon, no menu bar menu of its own — it lives in the status bar.
// The bundle also carries LSUIElement=true (scripts/build-macapp.sh) so it never flashes a
// Dock icon at launch; setting the policy here as well keeps `swift run` honest during
// development. NOTE: all TCC-dependent behaviour must be tested on the INSTALLED signed
// bundle, never on a `swift run` binary.
// Never fall through to the production controller for a preview invocation.
if CommandLine.arguments.contains("--pf-preview-hub") {
    #if DEBUG
    HubPreview.run(arguments: CommandLine.arguments)
    #else
    print("Hub preview requires a debug build.")
    exit(EXIT_FAILURE)
    #endif
}

if CommandLine.arguments.dropFirst().first == "--pf-preview-styles" {
    #if DEBUG
    StylePreview.run(arguments: CommandLine.arguments)
    #else
    print("Style preview requires a debug build.")
    exit(EXIT_FAILURE)
    #endif
}

if CommandLine.arguments.contains("--pf-import-quick-text") {
    do {
        let db = try FlowDatabase.defaultDatabase()
        guard try OwnerQuickText.consumeIfRequested(in: db, directory: db.rootDirectory) else {
            exit(EXIT_FAILURE)
        }
        print("Quick Text confirmed.")
        exit(EXIT_SUCCESS)
    } catch {
        print("Check the shortcut and existing library for conflicts.")
        exit(EXIT_FAILURE)
    }
}

// A check this version does not have must not open the real app a second time.
if let name = CommandLine.arguments.dropFirst().first, name.hasPrefix("--check-"), AppCheck(rawValue: name) == nil {
    print("This version of Personal Flow has no \(name).")
    exit(EXIT_FAILURE)
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
if let check = AppCheck(rawValue: CommandLine.arguments.dropFirst().first ?? "") {
    Task { @MainActor in
        do {
            try await check.run()
            exit(EXIT_SUCCESS)
        } catch {
            // Provider errors can contain response text. Only report a fixed, local stage.
            let stage = (error as? StyleCheck.Failure)?.line ?? "\((error as? AppCheck.Failure)?.rawValue ?? "setup or provider request")."
            print("Check stopped at \(stage)")
            exit(EXIT_FAILURE)
        }
    }
    application.run()
    exit(EXIT_FAILURE)
}
do {
    let controller = try AppController(database: FlowDatabase.defaultDatabase())
    application.delegate = controller
    application.run()
} catch {
    application.activate()
    let alert = NSAlert()
    alert.messageText = "Personal Flow couldn’t open its data"
    alert.informativeText = "Check your available storage and reopen Personal Flow. Your existing data is kept in place."
    alert.alertStyle = .critical
    alert.runModal()
}
