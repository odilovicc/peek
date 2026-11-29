// Animated face-scan glyph, drawn in SwiftUI (used on the island and the dashboard).
// idle: breathing brackets · scanning: face looks around, arc sweeps · success: morphs into a
// ring with a drawn checkmark · failure: amber.

import SwiftUI

struct FaceGlyph: View {
    enum State: Equatable { case idle, scanning, success, failure }

    let state: State
    var size: CGFloat = 32
    var color: Color = .white

    var body: some View {
        TimelineView(.animation(paused: state == .success || state == .failure)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let line = max(size * 0.065, 1.5)
            let look = state == .scanning ? CGFloat(sin(t * 3.2)) * size * 0.07 : 0
            let breathe = state == .idle ? 1 + CGFloat(sin(t * 2)) * 0.025 : 1

            ZStack {
                Brackets()
                    .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                    .opacity(state == .success ? 0 : 1)
                    .scaleEffect(state == .success ? 0.7 : breathe)

                Face()
                    .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                    .offset(x: look)
                    .opacity(state == .success ? 0 : 1)
                    .scaleEffect(state == .success ? 0.4 : 1)

                if state == .scanning {
                    Circle()
                        .trim(from: 0, to: 0.22)
                        .stroke(Theme.green, style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .rotationEffect(.radians(t * 5))
                        .frame(width: size * 1.28, height: size * 1.28)
                }

                Circle()
                    .trim(from: 0, to: state == .success ? 1 : 0)
                    .stroke(Theme.green, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))

                CheckmarkShape()
                    .trim(from: 0, to: state == .success ? 1 : 0)
                    .stroke(Theme.green, style: StrokeStyle(lineWidth: line * 1.25, lineCap: .round, lineJoin: .round))
                    .padding(size * 0.27)
            }
            .frame(width: size, height: size)
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.72), value: state)
    }

    private var tint: Color { state == .failure ? .orange : color }

    private struct Brackets: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            let length = r.width * 0.24, radius = r.width * 0.16
            for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0),
                                   (r.maxX, r.maxY, -1.0, -1.0), (r.minX, r.maxY, 1.0, -1.0)] {
                p.move(to: CGPoint(x: x, y: y + dy * length))
                p.addLine(to: CGPoint(x: x, y: y + dy * radius))
                p.addQuadCurve(to: CGPoint(x: x + dx * radius, y: y), control: CGPoint(x: x, y: y))
                p.addLine(to: CGPoint(x: x + dx * length, y: y))
            }
            return p
        }
    }

    private struct Face: Shape {
        func path(in r: CGRect) -> Path {
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
            var p = Path()
            p.move(to: pt(0.32, 0.34)); p.addLine(to: pt(0.32, 0.43))          // eyes
            p.move(to: pt(0.68, 0.34)); p.addLine(to: pt(0.68, 0.43))
            p.move(to: pt(0.52, 0.34)); p.addLine(to: pt(0.52, 0.55)); p.addLine(to: pt(0.46, 0.57))  // nose
            p.move(to: pt(0.34, 0.68)); p.addQuadCurve(to: pt(0.66, 0.68), control: pt(0.50, 0.81))    // smile
            return p
        }
    }
}
