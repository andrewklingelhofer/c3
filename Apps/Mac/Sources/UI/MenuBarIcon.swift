import AppKit

/// The Otoni logo (three stacked pebbles) as a monochrome menu bar template icon.
/// Template images are tinted by macOS, so it looks right on light and dark menu bars.
/// A small dot appears at the top right while an iPhone is connected.
enum MenuBarIcon {
    static let idle = make(filled: true, dot: false)
    static let connected = make(filled: true, dot: true)

    private static func make(filled: Bool, dot: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            // Pebbles from bottom to top (AppKit coordinates: y grows upward).
            let pebbles: [(rect: NSRect, angle: CGFloat)] = [
                (NSRect(x: 1.6, y: 1.4, width: 14.8, height: 6.4), -3),   // wide sage base
                (NSRect(x: 3.6, y: 7.0, width: 10.6, height: 5.0), 4),    // blue middle
                (NSRect(x: 5.8, y: 11.4, width: 7.6, height: 5.0), -12),  // small mint top
            ]
            NSColor.black.set()
            for p in pebbles {
                let path = NSBezierPath(ovalIn: NSRect(x: -p.rect.width / 2, y: -p.rect.height / 2, width: p.rect.width, height: p.rect.height))
                var t = AffineTransform(translationByX: p.rect.midX, byY: p.rect.midY)
                t.rotate(byDegrees: p.angle)
                path.transform(using: t)
                if filled {
                    path.fill()
                    // Thin gap between stones so they read as separate pebbles.
                    NSGraphicsContext.current?.compositingOperation = .destinationOut
                    path.lineWidth = 1.1
                    path.stroke()
                    NSGraphicsContext.current?.compositingOperation = .sourceOver
                    path.fill()
                } else {
                    path.lineWidth = 1.3
                    path.stroke()
                }
            }
            if dot {
                NSBezierPath(ovalIn: NSRect(x: 13.6, y: 13.4, width: 4.2, height: 4.2)).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Otoni"
        return image
    }
}
