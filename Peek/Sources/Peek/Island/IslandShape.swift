// The island silhouette. `.notch`: concave top corners flare into the screen edge so the island
// reads as the hardware notch growing; `.pill`: free-floating capsule for Macs without a notch.
// Idea from Glance's NotchShape (MIT); path written from scratch.

import AppKit
import SwiftUI

enum IslandStyle { case notch, pill }

struct IslandShape: Shape {
    var flare: CGFloat
    var bottomRadius: CGFloat
    var style: IslandStyle

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(flare, bottomRadius) }
        set { flare = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        if style == .pill {
            let r = min(bottomRadius, rect.height / 2, rect.width / 2)
            return RoundedRectangle(cornerRadius: r, style: .continuous).path(in: rect)
        }
        let f = max(0, min(flare, rect.width / 4, rect.height / 2))
        let b = max(0, min(bottomRadius, (rect.width - 2 * f) / 2, rect.height - f))
        // Cubic with control points at ~55% of the radius ≈ Apple's continuous-ish corner.
        let k: CGFloat = 0.552
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + f, y: rect.minY + f), control: CGPoint(x: rect.minX + f, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + f, y: rect.maxY - b))
        p.addCurve(to: CGPoint(x: rect.minX + f + b, y: rect.maxY),
                   control1: CGPoint(x: rect.minX + f, y: rect.maxY - b * (1 - k)),
                   control2: CGPoint(x: rect.minX + f + b * (1 - k), y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - f - b, y: rect.maxY))
        p.addCurve(to: CGPoint(x: rect.maxX - f, y: rect.maxY - b),
                   control1: CGPoint(x: rect.maxX - f - b * (1 - k), y: rect.maxY),
                   control2: CGPoint(x: rect.maxX - f, y: rect.maxY - b * (1 - k)))
        p.addLine(to: CGPoint(x: rect.maxX - f, y: rect.minY + f))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - f, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

/// Where and how big the hardware notch is on a screen.
struct NotchGeometry {
    let screen: NSScreen
    let style: IslandStyle
    /// Size of the resting island: the hardware notch, or a small pill.
    let restingSize: CGSize
    /// Flare on each side of the notch body (0 for the pill).
    let flare: CGFloat
    /// Distance from the screen's top edge to the island's top edge.
    let topInset: CGFloat

    init(screen: NSScreen) {
        self.screen = screen
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            style = .notch
            restingSize = CGSize(width: screen.frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
            flare = 10
            topInset = 0
        } else {
            style = .pill
            restingSize = CGSize(width: 130, height: 32)
            flare = 0
            topInset = screen.frame.maxY - screen.visibleFrame.maxY + 6
        }
    }

    /// Prefer the built-in display with a notch, then the main screen.
    static func preferred() -> NotchGeometry {
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        return NotchGeometry(screen: screen)
    }

    /// Height of the notch strip the content must stay below.
    var contentTopPadding: CGFloat { style == .notch ? restingSize.height : 0 }
}
