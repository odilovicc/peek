// Runs Vision requests with an automatic CPU fallback.
//
// On some Macs Vision's Neural Engine path fails on every call ("Could not build inference plan -
// ANECF error ... Cannot open additional blob file"). Glance swallowed that as "no face" and stalled
// forever. Here the first failure is retried on the CPU; once the CPU works, every later request goes
// straight there. The last error is kept so the UI can show it instead of failing silently.

import Foundation
import os
import Vision

enum VisionCompute {
    struct Status: Sendable {
        var usingCPUFallback = false
        /// Error that triggered the fallback (or the last unrecovered error).
        var lastError: String?
    }

    private static let state = OSAllocatedUnfairLock(initialState: Status())
    private static let log = Logger(subsystem: "dev.peek.app", category: "VisionCompute")

    static var status: Status { state.withLock { $0 } }

    static func perform(_ requests: [VNRequest], on handler: VNImageRequestHandler) throws {
        if status.usingCPUFallback {
            requests.forEach(pinToCPU)
            try handler.perform(requests)
            return
        }
        do {
            try handler.perform(requests)
        } catch {
            let message = error.localizedDescription
            log.error("Vision failed on default compute device, retrying on CPU: \(message, privacy: .public)")
            requests.forEach(pinToCPU)
            do {
                try handler.perform(requests)
            } catch {
                state.withLock { $0.lastError = error.localizedDescription }
                throw error
            }
            state.withLock { $0 = Status(usingCPUFallback: true, lastError: message) }
        }
    }

    private static func pinToCPU(_ request: VNRequest) {
        guard let stages = try? request.supportedComputeStageDevices else { return }
        for (stage, devices) in stages {
            if let cpu = devices.first(where: { if case .cpu = $0 { return true } else { return false } }) {
                request.setComputeDevice(cpu, for: stage)
            }
        }
    }
}
