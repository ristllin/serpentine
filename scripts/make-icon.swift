// Draws the app icon. Usage: swiftc make-icon.swift && ./make-icon out.iconset
import AppKit
let dir = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = points * scale, s = CGFloat(n)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let box = NSRect(x: s * 0.09, y: s * 0.09, width: s * 0.82, height: s * 0.82)
        NSGradient(starting: NSColor(white: 0.20, alpha: 1), ending: NSColor(white: 0.07, alpha: 1))!
            .draw(in: NSBezierPath(roundedRect: box, xRadius: s * 0.185, yRadius: s * 0.185), angle: -90)
        // A single winding line, lit from teal to lime.
        let path = NSBezierPath()
        path.move(to: NSPoint(x: s * 0.27, y: s * 0.32))
        path.curve(to: NSPoint(x: s * 0.50, y: s * 0.50), controlPoint1: NSPoint(x: s * 0.62, y: s * 0.16), controlPoint2: NSPoint(x: s * 0.70, y: s * 0.44))
        path.curve(to: NSPoint(x: s * 0.73, y: s * 0.68), controlPoint1: NSPoint(x: s * 0.30, y: s * 0.56), controlPoint2: NSPoint(x: s * 0.38, y: s * 0.84))
        let stroke = path.cgPath.copy(strokingWithWidth: s * 0.09, lineCap: .round, lineJoin: .round, miterLimit: 1)
        let cg = NSGraphicsContext.current!.cgContext
        cg.addPath(stroke)
        cg.clip()
        NSGradient(colors: [.systemTeal, .systemGreen, NSColor(red: 0.75, green: 0.95, blue: 0.3, alpha: 1)])!.draw(in: box, angle: 45)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: "\(dir)/icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
