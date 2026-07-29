// Phase 0A feasibility spike: hotkey capture, mic capture, route changes.
// Throwaway after 0A — but runs under the FINAL bundle id + Apple Development
// signature so the TCC grants it earns carry over to the real menu-bar app.

import AppKit
import AVFoundation

let logURL = URL(fileURLWithPath: NSHomeDirectory())
    .appendingPathComponent("Projects/personal-flow/spikes/macspike/spike-log.txt")

func log(_ line: String) {
    let stamp = String(format: "%.3f", ProcessInfo.processInfo.systemUptime)
    let full = "[\(stamp)] \(line)\n"
    FileHandle.standardOutput.write(full.data(using: .utf8)!)
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile(); h.write(full.data(using: .utf8)!); try? h.close()
    } else {
        try? full.write(to: logURL, atomically: true, encoding: .utf8)
    }
}

final class SpikeApp: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let status = NSTextField(labelWithString: "starting…")
    var tap: CFMachPort?
    var rightCmdDown = false
    var fnDown = false

    // Audio
    let engine = AVAudioEngine()
    var converter: AVAudioConverter?
    var outFile: AVAudioFile?
    var recordStart: Double = 0
    var firstBufferLogged = false

    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 560, height: 220),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Personal Flow Spike"
        let text = NSTextField(wrappingLabelWithString: """
        1. Press and release RIGHT COMMAND a few times, then hold it ~1s.
        2. Press and release the FN/GLOBE key a few times.
        3. Press ESC once.
        4. Click "Record 3s" and say anything. Unplug/plug AirPods if handy.
        Everything is logged to spikes/macspike/spike-log.txt — Claude reads that.
        """)
        text.frame = NSRect(x: 20, y: 70, width: 520, height: 120)
        status.frame = NSRect(x: 20, y: 16, width: 320, height: 24)
        let btn = NSButton(title: "Record 3s", target: self, action: #selector(record))
        btn.frame = NSRect(x: 420, y: 12, width: 120, height: 32)
        window.contentView?.addSubview(text)
        window.contentView?.addSubview(status)
        window.contentView?.addSubview(btn)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        log("=== spike launch; accessibilityTrusted=\(AXIsProcessTrusted()) ===")
        startEventTap()
        startGlobalMonitors()
        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in
            log("AUDIO route/configuration change — input now: \(self.engine.inputNode.inputFormat(forBus: 0))")
        }
        status.stringValue = "watching keys — see instructions"
    }

    // Mechanism A: CGEventTap (needs Accessibility; can also suppress events later)
    func startEventTap() {
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, _ in
                let code = event.getIntegerValueField(.keyboardEventKeycode)
                let flags = event.flags
                if type == .flagsChanged {
                    if code == 54 { log("TAP rightCmd \(flags.contains(.maskCommand) ? "DOWN" : "UP")") }
                    if code == 63 { log("TAP fn \(flags.contains(.maskSecondaryFn) ? "DOWN" : "UP")") }
                } else if type == .keyDown, code == 53 {
                    log("TAP esc keyDown")
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: nil)
        if let tap {
            let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            log("TAP created OK (Accessibility granted)")
        } else {
            log("TAP creation FAILED (Accessibility not granted yet)")
        }
    }

    // Mechanism B: NSEvent global monitor (flagsChanged historically permission-free)
    func startGlobalMonitors() {
        NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { e in
            if e.keyCode == 54 {
                let down = e.modifierFlags.contains(.command)
                if down != self.rightCmdDown {
                    self.rightCmdDown = down
                    log("MONITOR rightCmd \(down ? "DOWN" : "UP")")
                }
            }
            if e.keyCode == 63 {
                let down = e.modifierFlags.contains(.function)
                if down != self.fnDown {
                    self.fnDown = down
                    log("MONITOR fn \(down ? "DOWN" : "UP")")
                }
            }
        }
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { log("MONITOR esc keyDown") }
        }
        log("MONITOR installed (flagsChanged + keyDown)")
    }

    @objc func record() {
        status.stringValue = "recording 3s…"
        firstBufferLogged = false
        let input = engine.inputNode
        let native = input.inputFormat(forBus: 0)
        log("MIC native format: \(native)")
        let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000,
                                   channels: 1, interleaved: true)!
        converter = AVAudioConverter(from: native, to: target)
        let wav = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Projects/personal-flow/spikes/macspike/probe.wav")
        try? FileManager.default.removeItem(at: wav)
        outFile = try? AVAudioFile(forWriting: wav, settings: target.settings,
                                   commonFormat: .pcmFormatInt16, interleaved: true)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: native) { [weak self] buf, _ in
            guard let self else { return }
            if !self.firstBufferLogged {
                self.firstBufferLogged = true
                let ms = (ProcessInfo.processInfo.systemUptime - self.recordStart) * 1000
                log(String(format: "MIC first buffer after %.1f ms (%d frames)", ms, buf.frameLength))
            }
            guard let conv = self.converter, let out = self.outFile else { return }
            let cap = AVAudioFrameCount(Double(buf.frameLength) * (16000.0 / buf.format.sampleRate) + 32)
            guard let outBuf = AVAudioPCMBuffer(pcmFormat: out.processingFormat, frameCapacity: cap) else { return }
            var err: NSError?
            var served = false
            conv.convert(to: outBuf, error: &err) { _, st in
                if served { st.pointee = .noDataNow; return nil }
                served = true; st.pointee = .haveData; return buf
            }
            if let err { log("MIC convert error: \(err.localizedDescription)") }
            else { try? out.write(from: outBuf) }
        }
        recordStart = ProcessInfo.processInfo.systemUptime
        do {
            engine.prepare()
            try engine.start()
            log("MIC engine started")
        } catch {
            log("MIC engine start FAILED: \(error.localizedDescription)")
            status.stringValue = "mic failed — see log"
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            self.engine.inputNode.removeTap(onBus: 0)
            self.engine.stop()
            self.outFile = nil
            let size = (try? FileManager.default.attributesOfItem(
                atPath: wav.path)[.size] as? Int) ?? 0
            log("MIC wrote probe.wav (\(size) bytes, 16k mono int16)")
            self.status.stringValue = "recorded — press keys or record again"
        }
    }
}

let app = NSApplication.shared
let delegate = SpikeApp()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
