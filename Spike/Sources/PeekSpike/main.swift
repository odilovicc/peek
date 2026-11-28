// PeekSpike — milestone 1 risk spike. Not the real app.
import AppKit
import SwiftUI

struct SpikeView: View {
    @ObservedObject var lock: LockScreenTest
    @State private var axTrusted = KeystrokeInjector.isAccessibilityTrusted()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("1 · Secure Enclave + Touch ID") {
                HStack {
                    Text("Creates an SE key, writes a vault, unlocks it with Touch ID twice.")
                    Spacer()
                    Button("Run") { Task { await SecureEnclaveTest.run(log: lock.log) } }
                }.padding(4)
            }
            GroupBox("2 · Window on the lock screen   3 · Type password") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Accessibility: \(axTrusted ? "✅ granted" : "❌ not granted")")
                        Spacer()
                        Button("Grant…") { KeystrokeInjector.promptForAccessibility() }.disabled(axTrusted)
                    }
                    SecureField("Mac password (kept in memory only)", text: $lock.password)
                    Toggle("Type the password automatically after locking", isOn: $lock.autoType)
                    Stepper("Delay before typing: \(lock.typeDelay, specifier: "%.0f") s", value: $lock.typeDelay, in: 1...10)
                    HStack {
                        Button("Preview overlay") { lock.showOverlay(onLockScreen: false) }
                        Button("Hide") { lock.hideOverlay() }
                        Spacer()
                        Text("Then lock with ⌃⌘Q").foregroundStyle(.secondary)
                    }
                }.padding(4)
            }
            GroupBox("Log (also ~/Library/Logs/PeekSpike.log)") {
                ScrollView {
                    Text(lock.lines.joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 220)
            }
        }
        .padding(16)
        .frame(width: 560)
        .onReceive(timer) { _ in axTrusted = KeystrokeInjector.isAccessibilityTrusted() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var lock: LockScreenTest!

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            lock = LockScreenTest()
            window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
            window.title = "Peek Spike"
            window.contentView = NSHostingView(rootView: SpikeView(lock: lock))
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
