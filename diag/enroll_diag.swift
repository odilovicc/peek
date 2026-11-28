// Diagnostic: replays Glance's "Look straight at the camera" (center pose) gates on live
// camera frames and prints which gate fails. Build: swiftc -O enroll_diag.swift -o enroll_diag
import AVFoundation
import CoreImage
import CoreML
import Vision

let modelPath = "/Applications/Glance.app/Contents/Resources/ArcFace.mlmodelc"
let seconds = Double(CommandLine.arguments.dropFirst().first ?? "10") ?? 10

// Same constants as OnboardingController
let minFaceWidth: Float = 0.2
let qualityFloor: Float = 0.2
let yawCenterTol: Float = 0.18, pitchCenterTol: Float = 0.15
let yawOuterCap: Float = 0.51, pitchOuterCap: Float = 0.37
let widen: Float = 1.25
let cpuOnly = ProcessInfo.processInfo.environment["CPU_ONLY"] == "1"

func forceCPU(_ r: VNRequest) {
    guard cpuOnly, let stages = try? r.supportedComputeStageDevices else { return }
    for (stage, devices) in stages {
        if let cpu = devices.first(where: { if case .cpu = $0 { return true }; return false }) {
            r.setComputeDevice(cpu, for: stage)
        }
    }
}

// 1. ArcFace model check
do {
    let cfg = MLModelConfiguration(); cfg.computeUnits = .all
    let m = try MLModel(contentsOf: URL(fileURLWithPath: modelPath), configuration: cfg)
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, 112, 112, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &pb)
    let out = try m.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input_image": MLFeatureValue(pixelBuffer: pb!)]))
    print("ArcFace: OK, embedding size =", out.featureValue(for: "embedding")?.multiArrayValue?.count ?? -1)
} catch {
    print("ArcFace: FAILED ->", error.localizedDescription, "(Glance would fall back to Vision embedder and NEVER pass the 5-point gate)")
}

// 2. Camera
print("Camera auth:", AVCaptureDevice.authorizationStatus(for: .video).rawValue, "(3 = authorized)")
let sem = DispatchSemaphore(value: 0)
AVCaptureDevice.requestAccess(for: .video) { _ in sem.signal() }; sem.wait()

guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        ?? AVCaptureDevice.default(for: .video) else { print("No camera"); exit(1) }
print("Device:", device.localizedName, "| CPU_ONLY =", cpuOnly)

final class Delegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let ctx = CIContext()
    var frames = 0, pass = 0
    var fails: [String: Int] = [:]
    var lastPrint = Date.distantPast

    func captureOutput(_ o: AVCaptureOutput, didOutput sb: CMSampleBuffer, from c: AVCaptureConnection) {
        guard let px = CMSampleBufferGetImageBuffer(sb) else { return }
        var ci = CIImage(cvPixelBuffer: px)
        let src = ci.extent.size
        let long = max(src.width, src.height)
        if long > 640 { ci = ci.transformed(by: .init(scaleX: 640 / long, y: 640 / long)) }
        guard let cg = ctx.createCGImage(ci, from: ci.extent) else { return }
        frames += 1
        let verdict = evaluate(cg)
        if verdict == "PASS" { pass += 1 } else { fails[verdict, default: 0] += 1 }
        if Date().timeIntervalSince(lastPrint) > 0.5 {
            lastPrint = Date()
            print(String(format: "[src %.0fx%.0f] ", src.width, src.height) + detail)
        }
    }

    var detail = ""
    func evaluate(_ img: CGImage) -> String {
        let h = VNImageRequestHandler(cgImage: img, options: [:])
        let rect = VNDetectFaceRectanglesRequest()
        forceCPU(rect)
        do { try h.perform([rect]) } catch { detail = "vision error \(error)"; return "visionError" }
        guard let faces = rect.results, !faces.isEmpty else { detail = "no face"; return "noFace" }
        let q = VNDetectFaceCaptureQualityRequest(), lm = VNDetectFaceLandmarksRequest()
        q.inputFaceObservations = faces; lm.inputFaceObservations = faces
        forceCPU(q); forceCPU(lm)
        try? h.perform([q, lm])
        let idx = faces.indices.max { faces[$0].boundingBox.width * faces[$0].boundingBox.height < faces[$1].boundingBox.width * faces[$1].boundingBox.height }!
        let f = faces[idx]
        let w = Float(f.boundingBox.width)
        let quality = q.results.flatMap { $0.indices.contains(idx) ? $0[idx].faceCaptureQuality : nil }
        let land = lm.results.flatMap { $0.indices.contains(idx) ? $0[idx].landmarks : nil }
        let fivePoint = land.map { l in
            (l.leftPupil != nil || l.leftEye != nil) && (l.rightPupil != nil || l.rightEye != nil) && l.nose != nil && l.outerLips != nil
        } ?? false
        let yaw = f.yaw?.floatValue, pitch = f.pitch?.floatValue
        detail = String(format: "width=%.2f (need ≥%.2f) quality=%@ 5pt=%@ yaw=%@ pitch=%@ (center needs |yaw|<%.2f, |pitch|<%.2f; after 12s <%.2f/<%.2f)",
                        w, minFaceWidth, quality.map { String(format: "%.2f", $0) } ?? "nil", fivePoint ? "yes" : "NO",
                        yaw.map { String(format: "%+.3f", $0) } ?? "nil", pitch.map { String(format: "%+.3f", $0) } ?? "nil",
                        yawCenterTol, pitchCenterTol, yawCenterTol * widen, pitchCenterTol * widen)
        if w < minFaceWidth { return "tooFar" }
        guard let yaw, let pitch else { return "yawOrPitchNil" }
        if abs(yaw) >= yawOuterCap || abs(pitch) >= pitchOuterCap { return "excessiveTurn" }
        if let quality, quality < qualityFloor { return "lowQuality" }
        if !fivePoint { return "no5pointLandmarks" }
        if abs(yaw) >= yawCenterTol * widen { return "yawOutOfCenter" }
        if abs(pitch) >= pitchCenterTol * widen { return "pitchOutOfCenter" }
        return "PASS"
    }
}

let session = AVCaptureSession()
session.sessionPreset = .high
let input = try AVCaptureDeviceInput(device: device)
session.addInput(input)
// Glance picks the highest-resolution format regardless of fps — reproduce that
if let best = device.formats.max(by: {
    let l = CMVideoFormatDescriptionGetDimensions($0.formatDescription), r = CMVideoFormatDescriptionGetDimensions($1.formatDescription)
    return Int(l.width) * Int(l.height) < Int(r.width) * Int(r.height) }) {
    try? device.lockForConfiguration(); device.activeFormat = best; device.unlockForConfiguration()
    print("Active format:", best.formatDescription)
}
let output = AVCaptureVideoDataOutput()
output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
output.alwaysDiscardsLateVideoFrames = true
let delegate = Delegate()
let q = DispatchQueue(label: "cam")
output.setSampleBufferDelegate(delegate, queue: q)
session.addOutput(output)
session.startRunning()
print("Look straight at the screen as you would during onboarding for \(Int(seconds))s...\n")
Thread.sleep(forTimeInterval: seconds)
session.stopRunning()
q.sync {
    print("\n=== SUMMARY: frames=\(delegate.frames) pass=\(delegate.pass)")
    for (k, v) in delegate.fails.sorted(by: { $0.value > $1.value }) { print("  \(k): \(v)") }
    if delegate.frames == 0 { print("  -> camera delivered ZERO frames") }
}
