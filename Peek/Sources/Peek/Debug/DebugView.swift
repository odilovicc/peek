import AppKit
import SwiftUI

struct DebugView: View {
    @Bindable var model: DebugModel
    @State private var password = ""

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 10) {
                CameraPreviewView(session: model.camera.session, faces: model.latest.face.map { [$0] } ?? [])
                    .frame(width: 420, height: 315)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(alignment: .bottom) { issueBanner }
                HStack(alignment: .top, spacing: 12) {
                    alignedThumb
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Button(model.isStreaming ? "Стоп камера" : "Старт камера") {
                                model.isStreaming ? model.stopCamera() : model.startCamera()
                            }
                            Text("\(model.analysesPerSecond) кадр/с").foregroundStyle(.secondary)
                        }
                        if let error = model.camera.errorMessage { Text(error).foregroundStyle(.red).font(.caption) }
                        if let error = model.modelError { Text("ArcFace: \(error)").foregroundStyle(.red).font(.caption) }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                GroupBox("Vision") { visionStats.frame(maxWidth: .infinity, alignment: .leading).padding(4) }
                GroupBox("Совпадение") { matchSection.frame(maxWidth: .infinity, alignment: .leading).padding(4) }
                GroupBox("Хранилище") { vaultSection.frame(maxWidth: .infinity, alignment: .leading).padding(4) }
                if let message = model.message {
                    Text(message).font(.callout).foregroundStyle(message.hasPrefix("❌") ? .red : .green)
                }
            }
            .frame(width: 360)
        }
        .padding(16)
        .font(.system(.body, design: .rounded))
        .onAppear { model.startCamera() }
        .onDisappear { model.stopCamera() }
    }

    private var issueBanner: some View {
        Group {
            if let issue = model.latest.issue {
                Text(issue.message)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.red.opacity(0.85), in: Capsule())
            } else if model.latest.embedding != nil {
                Text("Лицо готово").padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.green.opacity(0.85), in: Capsule())
            }
        }
        .foregroundStyle(.white)
        .font(.callout.weight(.semibold))
        .padding(10)
    }

    private var alignedThumb: some View {
        Group {
            if let image = model.latest.alignedImage {
                Image(nsImage: NSImage(cgImage: image, size: NSSize(width: 112, height: 112)))
            } else {
                Color.gray.opacity(0.2)
            }
        }
        .frame(width: 112, height: 112)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .help("Что видит ArcFace (выровненное лицо 112×112)")
    }

    private var visionStats: some View {
        let a = model.latest
        let status = VisionCompute.status
        return VStack(alignment: .leading, spacing: 3) {
            row("Устройство", status.usingCPUFallback ? "CPU ✓" : "по умолчанию (ANE/GPU)")
            if status.usingCPUFallback, let err = status.lastError {
                Text("ⓘ Neural Engine недоступен, работаем на CPU — это нормально")
                    .font(.caption2).foregroundStyle(.secondary).help(err)
            } else if let err = status.lastError {
                Text(err).font(.caption2).foregroundStyle(.red).lineLimit(2).help(err)
            }
            row("Лиц в кадре", "\(a.faceCount)")
            row("Ширина лица", a.widthFraction.map { String(format: "%.0f%%", $0 * 100) } ?? "—")
            row("Качество", a.quality.map { String(format: "%.2f", $0) } ?? "—")
            row("Yaw / Pitch", "\(fmt(a.yaw)) / \(fmt(a.pitch))")
            row("Выравнивание", a.alignmentTier?.rawValue ?? "—")
            row("Детекция / ArcFace", String(format: "%.0f / %.0f мс", a.detectMs, a.embedMs))
        }
        .font(.system(.callout, design: .monospaced))
    }

    private var matchSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let m = model.match {
                Text(m.isMatch ? "✅ Это \(m.name)" : "❌ Не совпадает")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(m.isMatch ? .green : .red)
                row("Центроид", String(format: "%.3f", m.centroidSimilarity))
                row("Лучший сэмпл", String(format: "%.3f", m.maxSampleSimilarity))
                    .font(.system(.callout, design: .monospaced))
            } else {
                Text(model.vault.isUnlocked ? (model.sampleCount == 0 ? "Нет сохранённых лиц" : "Нет лица в кадре")
                                            : "Открой хранилище").foregroundStyle(.secondary)
            }
            HStack {
                Text("Порог")
                Slider(value: $model.threshold, in: 0.3...0.9)
                Text(String(format: "%.2f", model.threshold)).monospacedDigit()
            }
        }
    }

    private var vaultSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.vault.state {
            case .missing:
                Text("Не создано").foregroundStyle(.secondary)
                Button("Создать (Touch ID)") { model.createVault() }
            case .locked:
                Text("🔒 Закрыто").foregroundStyle(.secondary)
                Button("Открыть (Touch ID)") { model.unlockVault() }
            case .unlocked(let until):
                Text("🔓 Открыто до \(until.formatted(date: .omitted, time: .shortened))")
                Text("Лиц: \(model.identityCount), сэмплов: \(model.sampleCount), пароль: \(model.hasPassword ? "есть" : "нет")")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Захватить лицо") { model.captureSample() }
                        .disabled(model.latest.embedding == nil)
                    Button("Удалить лица") { model.clearFaces() }
                }
                HStack {
                    SecureField("Пароль от Мака", text: $password)
                    Button("Сохранить") { model.setPassword(password); password = "" }
                }
                HStack {
                    Button("Закрыть сессию") { model.lockVault() }
                    Spacer()
                    Button("Сбросить всё", role: .destructive) { model.resetVault() }
                }
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack { Text(title).foregroundStyle(.secondary); Spacer(); Text(value) }
    }

    private func fmt(_ v: Float?) -> String { v.map { String(format: "%+.2f", $0) } ?? "—" }
}
