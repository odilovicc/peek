// User preferences (UserDefaults). Nothing secret lives here.

import Foundation

enum LivenessSetting: String, CaseIterable {
    case off, light, heavy

    var title: String {
        switch self {
        case .off: return "Выключена"
        case .light: return "Light — только явные признаки экрана (слабая защита)"
        case .heavy: return "Heavy — ещё и поворот головы (3D)"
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

    /// Heavy by default: Light alone does not stop a photo.
    static var liveness: LivenessSetting {
        get { defaults.string(forKey: "Peek.liveness").flatMap(LivenessSetting.init) ?? .heavy }
        set { defaults.set(newValue.rawValue, forKey: "Peek.liveness") }
    }

    /// Fill password prompts from SecurityAgent / coreautha after a face match.
    static var unlocksSystemPrompts: Bool {
        get { defaults.object(forKey: "Peek.systemPrompts") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "Peek.systemPrompts") }
    }
}
