// Configurable global hotkeys via Carbon — work from any app and need no extra permission.

import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    var keyCode: Int
    /// Carbon modifier mask (controlKey | optionKey | cmdKey | shiftKey).
    var modifiers: Int

    /// Needs ⌃, ⌥ or ⌘ — a bare or ⇧-only key would hijack ordinary typing.
    var isValid: Bool { modifiers & (controlKey | optionKey | cmdKey) != 0 && Self.keyNames[keyCode] != nil }

    var display: String {
        var s = ""
        if modifiers & controlKey != 0 { s += "⌃" }
        if modifiers & optionKey != 0 { s += "⌥" }
        if modifiers & shiftKey != 0 { s += "⇧" }
        if modifiers & cmdKey != 0 { s += "⌘" }
        return s + (Self.keyNames[keyCode] ?? "?")
    }

    init(keyCode: Int, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init(event: NSEvent) {
        var mask = 0
        if event.modifierFlags.contains(.control) { mask |= controlKey }
        if event.modifierFlags.contains(.option) { mask |= optionKey }
        if event.modifierFlags.contains(.shift) { mask |= shiftKey }
        if event.modifierFlags.contains(.command) { mask |= cmdKey }
        self.init(keyCode: Int(event.keyCode), modifiers: mask)
    }

    var cocoaModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & controlKey != 0 { flags.insert(.control) }
        if modifiers & optionKey != 0 { flags.insert(.option) }
        if modifiers & shiftKey != 0 { flags.insert(.shift) }
        if modifiers & cmdKey != 0 { flags.insert(.command) }
        return flags
    }

    /// Physical keys by Latin name, so the label doesn't change with the keyboard layout.
    static let keyNames: [Int: String] = {
        var names: [Int: String] = [
            kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F",
            kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
            kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
            kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
            kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
            kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
            kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
            kVK_Space: "Space", kVK_Return: "↩",
        ]
        let function = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]
        for (i, code) in function.enumerated() { names[code] = "F\(i + 1)" }
        return names
    }()
}

enum ShortcutAction: String, CaseIterable {
    case lockCurrent, lockAll

    var title: String {
        switch self {
        case .lockCurrent: return "Заблокировать текущее приложение"
        case .lockAll: return "Заблокировать все защищённые"
        }
    }

    var standard: Shortcut {
        switch self {
        case .lockCurrent: return Shortcut(keyCode: kVK_ANSI_L, modifiers: controlKey | optionKey)
        case .lockAll: return Shortcut(keyCode: kVK_ANSI_L, modifiers: controlKey | optionKey | cmdKey)
        }
    }

    private var key: String { "Peek.shortcut.\(rawValue)" }

    var shortcut: Shortcut {
        get {
            UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? standard
        }
        nonmutating set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }
}

/// One Carbon handler for all of Peek's hotkeys, dispatching by id.
@MainActor
final class HotKeyCenter {
    var onAction: ((ShortcutAction) -> Void)?
    private var references: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private static let signature = OSType(0x5045_454B)   // "PEEK"

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard let context else { return noErr }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(context).takeUnretainedValue()
            let index = Int(id.id) - 1
            MainActor.assumeIsolated {   // Carbon delivers on the main thread
                if ShortcutAction.allCases.indices.contains(index) { center.onAction?(ShortcutAction.allCases[index]) }
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// (Re)registers every action with its current shortcut. Returns the actions that could not be registered.
    @discardableResult
    func register() -> [ShortcutAction] {
        unregister()
        var failed: [ShortcutAction] = []
        for (index, action) in ShortcutAction.allCases.enumerated() {
            let shortcut = action.shortcut
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index + 1))
            let status = RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(shortcut.modifiers), id,
                                             GetApplicationEventTarget(), 0, &reference)
            if status == noErr, let reference { references.append(reference) } else { failed.append(action) }
        }
        return failed
    }

    /// Used while recording a new shortcut, so pressing the old one doesn't fire it.
    func unregister() {
        references.forEach { UnregisterEventHotKey($0) }
        references = []
    }
}
