// Permissions and Mac-password verification.

import AppKit
import AVFoundation
import OpenDirectory

enum Permissions {
    enum Camera { case granted, notDetermined, denied }

    static var camera: Camera {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    static var accessibility: Bool { KeystrokeInjector.isAccessibilityTrusted() }

    /// Asks once; after a denial macOS won't ask again, so open System Settings instead.
    static func requestCamera() async {
        if camera == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
        } else {
            openSettings("Privacy_Camera")
        }
    }

    static func requestAccessibility() {
        if !KeystrokeInjector.promptForAccessibility() {
            openSettings("Privacy_Accessibility")
        }
    }

    static func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

enum PasswordVerifier {
    /// Checks the current user's login password via Open Directory, so a typo is caught at setup
    /// instead of at the lock screen. Note: failures count toward the account's lockout policy.
    static func verify(_ password: String) async -> Bool {
        await Task.detached {
            do {
                let node = try ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication))
                let record = try node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil)
                try record.verifyPassword(password)
                return true
            } catch {
                return false
            }
        }.value
    }
}
