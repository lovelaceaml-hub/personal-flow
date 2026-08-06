import AppKit

// Agent app: no Dock icon, no menu bar menu of its own — it lives in the status bar.
// The bundle also carries LSUIElement=true (scripts/build-macapp.sh) so it never flashes a
// Dock icon at launch; setting the policy here as well keeps `swift run` honest during
// development. NOTE: all TCC-dependent behaviour must be tested on the INSTALLED signed
// bundle, never on a `swift run` binary (PLAN.md guardrail).
let application = NSApplication.shared
let controller = AppController()
application.delegate = controller
application.setActivationPolicy(.accessory)
application.run()
