import AppKit
import Darwin
import Foundation
import PersonalFlowCore

// Agent app: no Dock icon, no menu bar menu of its own — it lives in the status bar.
// The bundle also carries LSUIElement=true (scripts/build-macapp.sh) so it never flashes a
// Dock icon at launch; setting the policy here as well keeps `swift run` honest during
// development. NOTE: all TCC-dependent behaviour must be tested on the INSTALLED signed
// bundle, never on a `swift run` binary (PLAN.md guardrail).
let loadedProfile = ClientProfile.load(
    infoDictionary: Bundle.main.infoDictionary ?? [:],
    environment: ProcessInfo.processInfo.environment
)
guard case let .start(profile) = StartupDecision.from(profile: loadedProfile) else {
    fputs(
        "Personal Flow: refusing to start — Info.plist has no valid PFClientProfile/PFStateRoot (fail closed)\n",
        stderr
    )
    exit(78)
}
let application = NSApplication.shared
let controller = AppController(profile: profile)
application.delegate = controller
application.setActivationPolicy(.accessory)
application.run()
