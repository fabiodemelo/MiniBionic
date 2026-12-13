import AppKit

/// The menu bar icon: Bionic's shape (a rounded square with three equal bars cut out),
/// redrawn in code and filled with a color.
enum StatusIcon {
    static let size = NSSize(width: 18, height: 18)
    static let spinnerSize = NSSize(width: 14, height: 18)
    static let gap: CGFloat = 3

    static func image(color: NSColor, spinnerAngle: CGFloat? = nil) -> NSImage {
        let width = size.width + (spinnerAngle == nil ? 0 : gap + spinnerSize.width)
        let image = NSImage(size: NSSize(width: width, height: size.height), flipped: true) { _ in
            drawSquare(color: color)
            if let angle = spinnerAngle {
                drawSpinner(in: NSRect(x: size.width + gap, y: 0, width: spinnerSize.width, height: spinnerSize.height),
                            angle: angle, color: color)
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func drawSquare(color: NSColor) {
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        defer { context.restoreGraphicsState() }
        let square = NSRect(x: 1.5, y: 1.5, width: 15, height: 15)
        color.setFill()
        NSBezierPath(roundedRect: square, xRadius: 3.6, yRadius: 3.6).fill()
        context.compositingOperation = .destinationOut
        for top in [5.3, 8.15, 11.0] {
            let bar = NSRect(x: 5, y: top, width: 8, height: 1.7)
            NSBezierPath(roundedRect: bar, xRadius: 0.85, yRadius: 0.85).fill()
        }
    }

    /// A faint ring with a bright quarter arc; `angle` (radians) turns the arc.
    private static func drawSpinner(in rect: NSRect, angle: CGFloat, color: NSColor) {
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let radius: CGFloat = 5
        let ring = NSBezierPath()
        ring.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        ring.lineWidth = 2
        NSColor.secondaryLabelColor.withAlphaComponent(0.22).setStroke()
        ring.stroke()

        let degrees = angle * 180 / .pi
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: degrees, endAngle: degrees + 140)
        arc.lineWidth = 2.4
        arc.lineCapStyle = .round
        color.setStroke()
        arc.stroke()
    }
}

/// Fades the icon between two colors: light blue ↔ light green when Bionic runs,
/// red ↔ pink (slower) when it doesn't.
enum IconPalette {
    struct Fade {
        let from: NSColor
        let to: NSColor
        /// Seconds for one full there-and-back cycle.
        let period: Double
    }

    static let lightBlue = NSColor(srgbRed: 0.45, green: 0.78, blue: 1.00, alpha: 1)

    static let running = Fade(
        from: lightBlue,
        to: NSColor(srgbRed: 0.50, green: 0.92, blue: 0.62, alpha: 1),
        period: 3)
    static let down = Fade(
        from: NSColor(srgbRed: 0.95, green: 0.22, blue: 0.22, alpha: 1),
        to: NSColor(srgbRed: 1.00, green: 0.62, blue: 0.78, alpha: 1),
        period: 6)

    static func color(_ fade: Fade, at time: TimeInterval) -> NSColor {
        let phase = (1 - cos(2 * .pi * time / fade.period)) / 2
        return fade.from.blended(withFraction: phase, of: fade.to) ?? fade.from
    }
}
