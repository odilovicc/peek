// Detects system password prompts that Peek may fill: the keyboard focus is a secure text field
// owned by SecurityAgent ("…wants to make changes", keychain access, installers) or coreautha
// (the password fallback of Touch ID prompts).
//
// The focus check is ALSO the safety gate before typing: the password is only typed while the
// focused element is still that secure field, so it can never land in a regular app.

import AppKit
import ApplicationServices

struct SystemPrompt: Equatable {
    let pid: pid_t
    let processName: String
}

enum SystemPromptProbe {
    static let allowedProcesses: Set<String> = ["SecurityAgent", "coreautha"]

    /// The prompt whose secure field currently has keyboard focus, if any. Blocking AX IPC — call off the main thread.
    static func focusedPasswordPrompt() -> SystemPrompt? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement

        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        guard (subrole as? String) == (kAXSecureTextFieldSubrole as String) else { return nil }

        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success,
              let name = processName(pid), allowedProcesses.contains(name) else { return nil }
        return SystemPrompt(pid: pid, processName: name)
    }

    private static func processName(_ pid: pid_t) -> String? {
        if let app = NSRunningApplication(processIdentifier: pid) {
            return app.executableURL?.lastPathComponent ?? app.localizedName
        }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }
}

@MainActor
final class SystemPromptWatcher {
    var onAppear: ((SystemPrompt) -> Void)?
    var onDisappear: (() -> Void)?

    private(set) var current: SystemPrompt?
    private var task: Task<Void, Never>?

    func start() {
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard PeekSettings.unlocksSystemPrompts, Permissions.accessibility,
                      !LockMonitor.isScreenLocked() else {
                    self?.update(nil)
                    continue
                }
                let prompt = await Task.detached { SystemPromptProbe.focusedPasswordPrompt() }.value
                self?.update(prompt)
            }
        }
    }

    private func update(_ prompt: SystemPrompt?) {
        guard prompt != current else { return }
        let previous = current
        current = prompt
        if let prompt { onAppear?(prompt) } else if previous != nil { onDisappear?() }
    }
}
