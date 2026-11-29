// Renders the Peek app icon (eyes peeking out from under the notch island) and packs it into
// Peek/Resources/Peek.icns plus docs/brand/icon.png. Usage: swift scripts/make-icon.swift
import AppKit

func color(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff)/255, green: CGFloat((hex >> 8) & 0xff)/255, blue: CGFloat(hex & 0xff)/255, alpha: a)
}
func capsule(_ r: CGRect) -> CGPath { let k = min(r.width, r.height)/2; return CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil) }
// y-up coordinates on a 1024 canvas, following Apple's icon grid (824 pt body).
func drawIcon(_ c: CGContext) {
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 188, cornerHeight: 188, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.30))
    c.addPath(shape); c.setFillColor(color(0x3D7BFF)); c.fillPath()
    c.restoreGState()

    c.saveGState(); c.addPath(shape); c.clip()
    let stops = [color(0x7C5CFF), color(0x3D7BFF), color(0x19D3B0)]
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops as CFArray, locations: nil)!
    c.drawLinearGradient(gradient, start: CGPoint(x: 180, y: 924), end: CGPoint(x: 860, y: 100), options: [])

    // The island hanging from the top edge…
    let island = CGRect(x: 262, y: 700, width: 500, height: 330)
    c.addPath(CGPath(roundedRect: island, cornerWidth: 130, cornerHeight: 130, transform: nil))
    c.setFillColor(color(0x05060A)); c.fillPath()

    // …and two eyes peeking out from under it.
    for x in [CGFloat(296), 540] {
        let eye = CGRect(x: x, y: 350, width: 188, height: 252)
        c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: color(0x000000, 0.26))
        c.addPath(capsule(eye)); c.setFillColor(color(0xFFFFFF)); c.fillPath(); c.restoreGState()
        let pupil = CGRect(x: eye.midX - 28, y: eye.midY - 70, width: 92, height: 112)
        c.addPath(capsule(pupil)); c.setFillColor(color(0x0B0D18)); c.fillPath()
        c.addEllipse(in: CGRect(x: pupil.midX + 2, y: pupil.maxY - 44, width: 28, height: 28))
        c.setFillColor(color(0xFFFFFF)); c.fillPath()
    }
    c.restoreGState()
}

func png(_ pixels: Int) throws -> Data {
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    drawIcon(c)
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let base = fm.fileExists(atPath: "Peek/Package.swift") ? URL(fileURLWithPath: fm.currentDirectoryPath) : root
let iconset = fm.temporaryDirectory.appendingPathComponent("Peek.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try png(size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let icns = base.appendingPathComponent("Peek/Resources/Peek.icns")
let brand = base.appendingPathComponent("docs/brand/icon.png")
for url in [icns, brand] { try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
try png(512).write(to: brand)
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try iconutil.run(); iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Icon written to \(icns.path)" : "iconutil failed")
