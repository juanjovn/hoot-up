import AppKit

// Finder supplies the two real icons and their labels. Render the backdrop
// at both pixel densities so the arrow stays crisp on Retina displays.
for scale in 1...2 {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600 * scale, pixelsHigh: 356 * scale,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    let colors = [NSColor(srgbRed: 0.74, green: 0.71, blue: 1, alpha: 1),
                  NSColor(srgbRed: 0.91, green: 0.89, blue: 1, alpha: 1),
                  NSColor(srgbRed: 1, green: 0.93, blue: 0.85, alpha: 1)]
    NSGradient(colors: colors)!.draw(in: NSRect(x: 0, y: 0, width: 600, height: 356), angle: -90)
    NSColor.white.withAlphaComponent(0.52).setFill()
    for (x, y, r) in [(0, 0, 86), (69, -25, 82), (124, -22, 56), (204, -83, 106),
                      (386, -79, 104), (476, -29, 66), (553, -31, 92), (614, 27, 76)] {
        NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
    }
    for (x,y,r) in [(74,285,8), (57,269,3), (540,307,5), (505,260,8), (370,85,5), (236,109,4)] {
        let star = NSBezierPath()
        for i in 0..<8 {
            let a = Double(i) * .pi / 4
            let d = Double(r) * (i.isMultiple(of: 2) ? 1 : 0.30)
            let p = NSPoint(x: Double(x) + cos(a)*d, y: Double(y) + sin(a)*d)
            if i == 0 { star.move(to: p) } else { star.line(to: p) }
        }
        star.close()
        star.fill()
    }
    let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.33, alpha: 1)
    func centered(_ string: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight) {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let text = NSAttributedString(string: string, attributes: [.foregroundColor: ink,
            .font: NSFont(descriptor: font.fontDescriptor.withDesign(.rounded)!, size: size)!])
        text.draw(at: NSPoint(x: (600 - text.size().width)/2, y: y))
    }
    centered("Install Hoot-Up", y: 278, size: 28, weight: .bold)
    centered("Drag the owl to Applications, then open it from there.", y: 251, size: 15, weight: .medium)
    NSColor(srgbRed: 0.36, green: 0.23, blue: 0.74, alpha: 0.85).setStroke()
    let arrow = NSBezierPath()
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 5
    arrow.move(to: NSPoint(x: 268, y: 168))
    arrow.line(to: NSPoint(x: 332, y: 168))
    arrow.move(to: NSPoint(x: 317, y: 183))
    arrow.line(to: NSPoint(x: 332, y: 168))
    arrow.line(to: NSPoint(x: 317, y: 153))
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let filename = scale == 1 ? "Install.png" : "Install@2x.png"
    try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/\(filename)"))
}
