// Human-readable event journal at ~/Library/Logs/Peek.log (also mirrored to os_log).
// Records what happened and why — triggers, similarities, liveness verdicts, outcomes.
// NEVER log the password, embeddings or images.

import Foundation
import os

enum EventLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Peek.log")
    private static let maxBytes = 1_000_000
    private static let queue = DispatchQueue(label: "dev.peek.eventlog")
    private static let logger = Logger(subsystem: "dev.peek.app", category: "events")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    /// Only the real app writes — unit tests exercise the vault too and must not pollute the journal.
    private static let enabled = Bundle.main.bundleIdentifier == "dev.peek.app"

    static func log(_ category: String, _ message: String) {
        guard enabled else { return }
        let now = Date()
        logger.info("[\(category, privacy: .public)] \(message, privacy: .public)")
        queue.async {
            let line = "\(formatter.string(from: now))  [\(category)] \(message)\n"
            rotateIfNeeded()
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    private static func rotateIfNeeded() {
        let fm = FileManager.default
        guard let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > maxBytes else { return }
        let old = url.deletingPathExtension().appendingPathExtension("1.log")
        try? fm.removeItem(at: old)
        try? fm.moveItem(at: url, to: old)
    }
}
