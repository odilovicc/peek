// "Open at login" via SMAppService, plus the "macOS wants the password typed by hand" check.

import LocalAuthentication
import ServiceManagement

enum LoginItem {
    private static let initializedKey = "Peek.loginItemInitialized"

    /// Only the installed copy may register — build/ folders get wiped on every rebuild.
    static var isInstalled: Bool { Bundle.main.bundlePath.hasPrefix("/Applications/") }

    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "enabled"
        case .requiresApproval: return "requires approval in System Settings → Login Items"
        case .notRegistered: return "not registered"
        case .notFound: return "not found"
        @unknown default: return "unknown"
        }
    }

    static func setEnabled(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            EventLog.log("app", "login item change failed: \(error.localizedDescription)")
        }
        EventLog.log("app", "login item: \(statusDescription)")
    }

    /// Turns it on once, on the first launch of the installed app; later the user's menu choice wins.
    static func enableOnFirstInstalledLaunch() {
        guard isInstalled, !UserDefaults.standard.bool(forKey: initializedKey) else { return }
        UserDefaults.standard.set(true, forKey: initializedKey)
        setEnabled(true)
    }
}

enum SystemAuthState {
    /// True when macOS has locked out biometrics and insists on a typed password (e.g. after too
    /// many failed Touch ID attempts). Peek stays out of the way then: no scan, no Touch ID prompt.
    static var requiresManualPassword: Bool {
        var error: NSError?
        _ = LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return error?.code == LAError.biometryLockout.rawValue
    }
}
