// Peek's own mark (eyes peeking from under the notch). SF Symbols can't be used as a logo.

import AppKit
import SwiftUI

enum Brand {
    /// Monochrome menu-bar glyph; a template image so macOS tints it for light and dark bars.
    static let menuBarIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            // island at the top
            NSBezierPath(roundedRect: NSRect(x: 3.5, y: 12.5, width: 11, height: 4.5), xRadius: 2.25, yRadius: 2.25).fill()
            // two eyes with punched-out pupils
            for x in [CGFloat(2), 9.75] {
                let eye = NSBezierPath(roundedRect: NSRect(x: x, y: 1.5, width: 6.25, height: 9), xRadius: 3.1, yRadius: 3.1)
                eye.append(NSBezierPath(ovalIn: NSRect(x: x + 2.4, y: 3.3, width: 2.9, height: 3.6)).reversed)
                eye.fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Peek"
        return image
    }()
}

/// The app icon as the in-app logo.
struct BrandMark: View {
    var size: CGFloat = 30
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: size, height: size)
    }
}
