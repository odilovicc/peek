import AVFoundation
import SwiftUI

enum IslandPalette {
    static let green = Color(red: 0.19, green: 0.82, blue: 0.35)
    static let secondary = Color.white.opacity(0.6)
    static let fill = Color.white.opacity(0.12)
}

struct IslandButtonStyle: ButtonStyle {
    var prominent = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 20).padding(.vertical, 9)
            .foregroundStyle(prominent ? Color.black : Color.white)
            .background(Capsule().fill(prominent ? Color.white : IslandPalette.fill))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

struct OnboardingView: View {
    let model: OnboardingModel

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                switch model.step {
                case .welcome: WelcomeStep(model: model)
                case .permissions: PermissionsStep(model: model)
                case .scan: ScanStep(model: model)
                case .password: PasswordStep(model: model)
                case .done: DoneStep()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
            .id(model.step)

            if model.step != .done {
                Button { model.cancel() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(IslandPalette.secondary)
                        .frame(width: 26, height: 26).background(Circle().fill(IslandPalette.fill))
                }
                .buttonStyle(.plain)
                .padding(14)
            }
        }
        .foregroundStyle(.white)
        .animation(.easeInOut(duration: 0.25), value: model.step)
    }
}

private struct WelcomeStep: View {
    let model: OnboardingModel
    var body: some View {
        HStack(spacing: 24) {
            Image(systemName: "faceid").font(.system(size: 58, weight: .light)).foregroundStyle(IslandPalette.green)
            VStack(alignment: .leading, spacing: 7) {
                Text("Peek").font(.system(size: 26, weight: .bold))
                Text("Разблокируй Мак взглядом").font(.system(size: 15)).foregroundStyle(IslandPalette.secondary)
                Button("Настроить") { model.begin() }.buttonStyle(IslandButtonStyle()).padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 36)
    }
}

private struct PermissionsStep: View {
    let model: OnboardingModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Нужны два разрешения").font(.system(size: 17, weight: .semibold))
            row("camera.fill", "Камера", "чтобы видеть лицо", model.cameraGranted) { model.grantCamera() }
            row("keyboard", "Универсальный доступ", "чтобы вводить пароль", model.accessibilityGranted) { model.grantAccessibility() }
            HStack {
                Spacer()
                Button("Дальше") { model.continueFromPermissions() }
                    .buttonStyle(IslandButtonStyle())
                    .disabled(!model.canContinueFromPermissions)
                    .opacity(model.canContinueFromPermissions ? 1 : 0.4)
            }
        }
        .padding(.horizontal, 32)
    }

    private func row(_ icon: String, _ title: String, _ hint: String, _ granted: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 16)).frame(width: 26).foregroundStyle(IslandPalette.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .medium))
                Text(hint).font(.system(size: 12)).foregroundStyle(IslandPalette.secondary)
            }
            Spacer()
            if granted {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(IslandPalette.green).font(.system(size: 21))
            } else {
                Button("Разрешить", action: action).buttonStyle(IslandButtonStyle(prominent: false))
            }
        }
    }
}

private struct ScanStep: View {
    let model: OnboardingModel
    var body: some View {
        VStack(spacing: 18) {
            FaceScanRing(session: model.session, captureSession: model.core.camera.session, finished: model.scanFinished)
                .frame(width: 244, height: 244)
            Text(model.session.feedback.message)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(feedbackColor)
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: model.session.feedback)
        }
        .padding(.top, 14)
    }

    private var feedbackColor: Color {
        switch model.session.feedback {
        case .complete: return IslandPalette.green
        case .problem, .tooMuch, .tooFar: return .orange
        default: return .white
        }
    }
}

private struct PasswordStep: View {
    let model: OnboardingModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Пароль от Мака").font(.system(size: 17, weight: .semibold))
            Text("Peek введёт его за тебя, когда узнает лицо. Хранится зашифрованным под Touch ID.")
                .font(.system(size: 12)).foregroundStyle(IslandPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                SecureField("Пароль", text: Binding(get: { model.password }, set: { model.password = $0 }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Capsule().fill(IslandPalette.fill))
                    .focused($focused)
                    .onSubmit { model.savePassword() }
                    .disabled(model.isSaving)
                Button { model.savePassword() } label: {
                    if model.isSaving { ProgressView().controlSize(.small).tint(.black) } else { Text("Сохранить") }
                }
                .buttonStyle(IslandButtonStyle())
            }
            Text(model.passwordError ?? " ").font(.system(size: 12, weight: .medium)).foregroundStyle(.orange)
        }
        .padding(.horizontal, 32)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { focused = true } }
    }
}

private struct DoneStep: View {
    @State private var drawn = false
    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().stroke(IslandPalette.green.opacity(0.25), lineWidth: 4)
                CheckmarkShape().trim(from: 0, to: drawn ? 1 : 0)
                    .stroke(IslandPalette.green, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    .padding(16)
            }
            .frame(width: 72, height: 72)
            Text("Готово").font(.system(size: 17, weight: .semibold))
        }
        .onAppear { withAnimation(.easeOut(duration: 0.45).delay(0.1)) { drawn = true } }
    }
}

struct CheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.maxY - rect.height * 0.12))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.1))
        return p
    }
}

/// Face-ID-style ring: circular camera preview inside 72 ticks. Captured pose sectors turn green,
/// the target sector pulses white, ticks toward the current head direction stretch.
struct FaceScanRing: View {
    let session: EnrollmentSession
    let captureSession: AVCaptureSession
    let finished: Bool
    @State private var pulse = false

    private let tickCount = 72

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let previewDiameter = side - 62
            ZStack {
                CameraPreviewView(session: captureSession)
                    .frame(width: previewDiameter, height: previewDiameter)
                    .clipShape(Circle())
                    .opacity(finished ? 0 : 1)
                    .scaleEffect(finished ? 0.9 : 1)
                if finished {
                    Image(systemName: "checkmark").font(.system(size: 52, weight: .semibold))
                        .foregroundStyle(IslandPalette.green).transition(.scale.combined(with: .opacity))
                }
                ForEach(0..<tickCount, id: \.self) { i in
                    let angle = Double(i) / Double(tickCount) * 360
                    Capsule()
                        .fill(color(at: angle))
                        .frame(width: 3.5, height: length(at: angle))
                        .offset(y: -(previewDiameter / 2 + 10 + length(at: angle) / 2))
                        .rotationEffect(.degrees(angle))
                        .animation(.easeOut(duration: 0.18), value: length(at: angle))
                }
            }
            .frame(width: side, height: side)
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: finished)
        .onAppear { withAnimation(.easeInOut(duration: 0.8).repeatForever()) { pulse = true } }
    }

    private func distance(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }

    private func isCaptured(_ angle: Double) -> Bool {
        finished || session.capturedPoses.contains { pose in
            pose.compassAngle.map { distance($0, angle) <= 22.5 } ?? false
        }
    }

    private func isTarget(_ angle: Double) -> Bool {
        guard let target = session.currentPose?.compassAngle else { return false }
        return distance(target, angle) <= 22.5
    }

    private func color(at angle: Double) -> Color {
        if isCaptured(angle) { return IslandPalette.green }
        if isTarget(angle) { return .white.opacity(pulse ? 0.9 : 0.45) }
        if session.currentPose == .center { return .white.opacity(pulse ? 0.45 : 0.2) }
        return .white.opacity(0.22)
    }

    private func length(at angle: Double) -> CGFloat {
        guard !finished, let turn = session.headTurn else { return 11 }
        let falloff = max(0, 1 - distance(turn.angle, angle) / 30)
        return 11 + CGFloat(falloff * turn.progress) * 11
    }
}
