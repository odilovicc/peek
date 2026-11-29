// User preferences (UserDefaults). Nothing secret lives here.

import AppKit
import Foundation

enum LivenessSetting: String, CaseIterable {
    case off, light, heavy

    var title: String {
        switch self {
        case .off: return "Выключена"
        case .light: return "Light"
        case .heavy: return "Heavy"
        }
    }

    var explanation: String {
        switch self {
        case .off: return "Только сравнение лица. Мак откроется по твоей фотографии."
        case .light: return "Отклоняет лишь явную рамку телефона. Фото может пройти."
        case .heavy: return "Плюс нужен поворот головы (3D). Защищает от фото, но не от видео."
        }
    }

    /// Higher is safer — used to ask for Touch ID before weakening protection.
    var strength: Int {
        switch self {
        case .off: return 0
        case .light: return 1
        case .heavy: return 2
        }
    }

    var mode: LivenessMode? {
        switch self {
        case .off: return nil
        case .light: return .light
        case .heavy: return .heavy
        }
    }
}

enum PeekSettings {
    private static let defaults = UserDefaults.standard

    private static func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }

    /// Heavy by default: Light alone does not stop a photo.
    static var liveness: LivenessSetting {
        get { defaults.string(forKey: "Peek.liveness").flatMap(LivenessSetting.init) ?? .heavy }
        set { defaults.set(newValue.rawValue, forKey: "Peek.liveness") }
    }

    /// Fill password prompts from SecurityAgent / coreautha after a face match.
    static var unlocksSystemPrompts: Bool {
        get { bool("Peek.systemPrompts", true) }
        set { defaults.set(newValue, forKey: "Peek.systemPrompts") }
    }

    static var scansOnWake: Bool {
        get { bool("Peek.scanOnWake", true) }
        set { defaults.set(newValue, forKey: "Peek.scanOnWake") }
    }

    /// Off by default: otherwise Peek reopens a Mac you just locked while sitting in front of it.
    static var scansOnManualLock: Bool {
        get { bool("Peek.scanOnLock", false) }
        set { defaults.set(newValue, forKey: "Peek.scanOnLock") }
    }

    /// Any key or trackpad touch on the lock screen starts a scan.
    static var scansOnTouch: Bool {
        get { bool("Peek.scanOnTouch", true) }
        set { defaults.set(newValue, forKey: "Peek.scanOnTouch") }
    }

    static let thresholdRange: ClosedRange<Float> = 0.55...0.80

    static var matchThreshold: Float {
        get {
            let value = defaults.object(forKey: "Peek.matchThreshold") as? Float ?? FaceMatcher.defaultThreshold
            return min(max(value, thresholdRange.lowerBound), thresholdRange.upperBound)
        }
        set { defaults.set(newValue, forKey: "Peek.matchThreshold") }
    }

    static var scanTimeout: TimeInterval {
        get { defaults.object(forKey: "Peek.scanTimeout") as? Double ?? 8 }
        set { defaults.set(newValue, forKey: "Peek.scanTimeout") }
    }

    static var sessionHours: Int {
        get { defaults.object(forKey: "Peek.sessionHours") as? Int ?? 8 }
        set { defaults.set(newValue, forKey: "Peek.sessionHours") }
    }

    static var haptics: Bool {
        get { bool("Peek.haptics", true) }
        set { defaults.set(newValue, forKey: "Peek.haptics") }
    }

    static func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        guard haptics else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}
