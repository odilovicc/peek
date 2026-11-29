// Click, press a combination, done. Esc cancels.

import AppKit
import SwiftUI

struct ShortcutRecorder: View {
    let model: SettingsModel
    let action: ShortcutAction
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button { recording ? stop() : start() } label: {
                Text(recording ? "Нажми сочетание…" : model.shortcuts[action]?.display ?? action.standard.display)
                    .font(.system(size: 13, weight: .semibold, design: recording ? .default : .rounded))
                    .frame(minWidth: 128)
            }
            .buttonStyle(PillButtonStyle(kind: recording ? .primary : .secondary))
            Button { model.setShortcut(action.standard, for: action) } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(PillButtonStyle())
                .help("Вернуть \(action.standard.display)")
                .disabled(model.shortcuts[action] == action.standard)
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        model.onRecordingShortcut(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stop()
                return nil
            }
            let shortcut = Shortcut(event: event)
            guard shortcut.isValid else {
                NSSound.beep()
                return nil
            }
            model.setShortcut(shortcut, for: action)
            stop()
            return nil
        }
    }

    private func stop() {
        guard recording else { return }
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        model.onRecordingShortcut(false)
    }
}
