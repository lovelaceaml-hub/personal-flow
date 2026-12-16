import AppKit
import Security
import CoreImage

let args = CommandLine.arguments
if args.count == 1 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.activate(ignoringOtherApps:true)
    let control = Bundle.main.resourceURL!.appendingPathComponent("control.sh")
    func run(_ command: String) -> String {
        let child = Process()
        child.executableURL = URL(fileURLWithPath:"/bin/bash")
        child.arguments = [control.path,command]
        let output = Pipe()
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        do {
            try child.run()
            child.waitUntilExit()
            guard child.terminationStatus == 0 else { return "error" }
            return String(decoding:output.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
                .trimmingCharacters(in:.whitespacesAndNewlines)
        } catch { return "error" }
    }
    let alert = NSAlert()
    let status = run("status")
    alert.messageText = "Personal Flow Family"
    alert.informativeText = status == "paired"
        ? "One phone is paired. Keep this Mac awake and on the same Wi-Fi during dictation. Pairing a different phone disconnects the previous phone."
        : "Show a five-minute code to connect one iPhone. Speech and writing requests will use your existing services and can incur usage charges. Your notes and sync keys stay private."
    alert.addButton(withTitle:"Show pairing code")
    alert.addButton(withTitle:"Close")
    if status=="paired" || status=="waiting" { alert.addButton(withTitle:"Disconnect") }
    let response = alert.runModal()
    guard response != .alertSecondButtonReturn else { exit(0) }
    let result = run(response == .alertFirstButtonReturn ? "pair":"revoke")
    if result == "error" || result == "revoked" {
        let notice = NSAlert()
        notice.messageText = result == "revoked" ? "Family access is off" : "Could not connect to the family service"
        notice.informativeText = result == "revoked"
            ? "The family phone can still type offline. Generate a new code to reconnect."
            : "Check Wi-Fi, make sure your Mac Keychain is unlocked, then reopen Family Setup."
        notice.runModal()
    }
    exit(0)
}
guard args.count == 2 else { exit(2) }
let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "app.personalflow.family.local",
    kSecAttrAccount as String: "mac-identity-v1"
]
switch args[1] {
case "get":
    var info = stat()
    guard fstat(STDOUT_FILENO, &info) == 0, (info.st_mode & S_IFMT) == S_IFIFO || (info.st_mode & S_IFMT) == S_IFSOCK else { exit(2) }
    var request = query
    request[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &result)
    if status == errSecItemNotFound { exit(44) }
    guard status == errSecSuccess, let data = result as? Data else { exit(1) }
    FileHandle.standardOutput.write(data)
case "save":
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard !input.isEmpty, input.count <= 32768 else { exit(1) }
    let fields: [String: Any] = [kSecValueData as String:input, kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
    var status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
    if status == errSecItemNotFound {
        status = SecItemAdd(query.merging(fields) { _,new in new } as CFDictionary, nil)
    }
    guard status == errSecSuccess else { exit(1) }
case "show":
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard input.count < 260, input.starts(with: Data("pf-family-v1|".utf8)),
          let filter = CIFilter(name:"CIQRCodeGenerator") else { exit(2) }
    filter.setValue(input, forKey:"inputMessage")
    filter.setValue("M", forKey:"inputCorrectionLevel")
    guard let raw = filter.outputImage else { exit(1) }
    let padded = raw.extent.insetBy(dx:-5,dy:-5)
    let code = raw.composited(over: CIImage(color:.white).cropped(to:padded))
        .transformed(by: CGAffineTransform(scaleX:5,y:5))
    guard let cg = CIContext().createCGImage(code, from:code.extent) else { exit(1) }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let alert = NSAlert()
    alert.messageText = "Connect family dictation"
    alert.informativeText = "On her iPhone, join the same Wi-Fi, open Personal Flow, then tap Scan family code. This code works once for five minutes. A new pairing replaces the previous phone."
    let view = NSImageView(frame:NSRect(x:0,y:0,width:cg.width,height:cg.height))
    view.image = NSImage(cgImage:cg,size:view.frame.size)
    alert.accessoryView = view
    alert.addButton(withTitle:"Close")
    alert.window.sharingType = .none
    app.activate(ignoringOtherApps:true)
    DispatchQueue.main.asyncAfter(deadline:.now()+300) { NSApp.abortModal() }
    _ = alert.runModal()
default: exit(2)
}
