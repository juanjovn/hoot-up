import AppKit

enum MenuIcon {
    /// A small monochrome owl with eye cutouts keeps its silhouette in either menu bar appearance.
    @MainActor static let owl: NSImage = {
        let image = NSImage(size: .init(width: 18, height: 18), flipped: true) { _ in
            let outline = NSBezierPath()
            outline.move(to: NSPoint(x: 1.4, y: 1.5))
            outline.curve(to: NSPoint(x: 5.2, y: 3.1), controlPoint1: NSPoint(x: 2, y: 0.8), controlPoint2: NSPoint(x: 4, y: 2.8))
            outline.curve(to: NSPoint(x: 12.8, y: 3.1), controlPoint1: NSPoint(x: 7.5, y: 2.1), controlPoint2: NSPoint(x: 10.5, y: 2.1))
            outline.curve(to: NSPoint(x: 16.6, y: 1.5), controlPoint1: NSPoint(x: 14, y: 2.8), controlPoint2: NSPoint(x: 16, y: 0.8))
            outline.curve(to: NSPoint(x: 9, y: 16.6), controlPoint1: NSPoint(x: 18, y: 9.5), controlPoint2: NSPoint(x: 17, y: 16.6))
            outline.curve(to: NSPoint(x: 1.4, y: 1.5), controlPoint1: NSPoint(x: 1, y: 16.6), controlPoint2: NSPoint(x: 0, y: 9.5))
            outline.close()
            outline.windingRule = .evenOdd
            for x in [5.65, 12.35] {
                outline.appendOval(in: NSRect(x: x-2.8, y: 5.2, width: 5.6, height: 5.6))
                outline.appendOval(in: NSRect(x: x-1.25, y: 6.7, width: 2.5, height: 2.5))
            }
            outline.move(to: NSPoint(x: 7.1, y: 11.1))
            outline.line(to: NSPoint(x: 10.9, y: 11.1))
            outline.line(to: NSPoint(x: 9, y: 13.6))
            outline.close()
            NSColor.black.setFill()
            outline.fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
