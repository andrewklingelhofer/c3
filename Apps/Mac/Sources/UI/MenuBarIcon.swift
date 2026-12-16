import AppKit

/// The C3 logo as a monochrome menu bar template icon.
/// Template images are tinted by macOS, so it looks right on light and dark menu bars.
/// A small dot appears at the top right while an iPhone is connected.
enum MenuBarIcon {
    static let idle = make(dot: false)
    static let connected = make(dot: true)

    private static func make(dot: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.set()
            let mark = NSBezierPath()
            mark.lineWidth = 2.1
            mark.lineCapStyle = .round
            mark.move(to: NSPoint(x: 7, y: 13))
            mark.appendArc(withCenter: NSPoint(x: 5.5, y: 9), radius: 4, startAngle: 90, endAngle: 270)
            mark.line(to: NSPoint(x: 7, y: 5))
            mark.move(to: NSPoint(x: 10, y: 13))
            mark.appendArc(withCenter: NSPoint(x: 13, y: 11), radius: 2, startAngle: 90, endAngle: -90, clockwise: true)
            mark.line(to: NSPoint(x: 10, y: 9))
            mark.appendArc(withCenter: NSPoint(x: 13, y: 7), radius: 2, startAngle: 90, endAngle: -90, clockwise: true)
            mark.line(to: NSPoint(x: 10, y: 5))
            mark.stroke()
            if dot {
                NSBezierPath(ovalIn: NSRect(x: 15, y: 15, width: 3, height: 3)).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "C3"
        return image
    }
}
