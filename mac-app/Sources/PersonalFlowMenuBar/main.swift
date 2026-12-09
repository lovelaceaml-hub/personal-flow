import AppKit
import PersonalFlowContracts

// Agent app: no Dock icon, no menu bar menu of its own — it lives in the status bar.
// The bundle also carries LSUIElement=true (scripts/build-macapp.sh) so it never flashes a
// Dock icon at launch; setting the policy here as well keeps `swift run` honest during
// development. NOTE: all TCC-dependent behaviour must be tested on the INSTALLED signed
// bundle, never on a `swift run` binary (PLAN.md guardrail).
let application = NSApplication.shared
application.setActivationPolicy(.accessory)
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
