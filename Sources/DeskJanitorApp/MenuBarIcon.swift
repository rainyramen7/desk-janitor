import AppKit

@MainActor
enum MenuBarIcon {
    private static let watchingIcon = makeBroomImage(filled: true)
    private static let pausedIcon = makeBroomImage(filled: false)

    static func broom(isWatching: Bool) -> NSImage {
        isWatching ? watchingIcon : pausedIcon
    }

    private static func makeBroomImage(filled: Bool) -> NSImage {
        let size: CGFloat = 18
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

            // Tilt diagonally so the silhouette reads instantly as a broom at 18pt
            ctx.translateBy(x: 9, y: 9)
            ctx.rotate(by: -38 * .pi / 180)
            ctx.translateBy(x: -9, y: -9)

            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let handle = NSBezierPath()
            handle.move(to: NSPoint(x: 9, y: 16.5))
            handle.line(to: NSPoint(x: 9, y: 8.6))
            handle.lineCapStyle = .round

            let band = NSBezierPath(
                roundedRect: NSRect(x: 6.2, y: 7.0, width: 5.6, height: 2.0),
                xRadius: 0.7,
                yRadius: 0.7
            )

            let bristles = NSBezierPath()
            bristles.move(to: NSPoint(x: 6.0, y: 6.2))
            bristles.line(to: NSPoint(x: 12.0, y: 6.2))
            bristles.line(to: NSPoint(x: 13.7, y: 2.1))
            bristles.curve(
                to: NSPoint(x: 12.7, y: 1.3),
                controlPoint1: NSPoint(x: 13.9, y: 1.6),
                controlPoint2: NSPoint(x: 13.4, y: 1.3)
            )
            bristles.line(to: NSPoint(x: 5.3, y: 1.3))
            bristles.curve(
                to: NSPoint(x: 4.3, y: 2.1),
                controlPoint1: NSPoint(x: 4.6, y: 1.3),
                controlPoint2: NSPoint(x: 4.1, y: 1.6)
            )
            bristles.close()

            if filled {
                NSColor.black.set()
                handle.lineWidth = 2.0
                handle.stroke()
                band.fill()
                bristles.fill()

                // Negative-space notches for crisp bristle definition
                ctx.setBlendMode(.clear)
                ctx.setLineWidth(1.05)
                ctx.move(to: CGPoint(x: 7.6, y: 1.0))
                ctx.addLine(to: CGPoint(x: 7.9, y: 4.3))
                ctx.move(to: CGPoint(x: 10.4, y: 1.0))
                ctx.addLine(to: CGPoint(x: 10.1, y: 4.3))
                ctx.strokePath()
            } else {
                NSColor.black.withAlphaComponent(0.65).set()
                handle.lineWidth = 1.6
                handle.stroke()
                band.lineWidth = 1.2
                band.stroke()
                bristles.lineWidth = 1.3
                bristles.stroke()
            }

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = filled ? "DeskJanitor (Watching)" : "DeskJanitor (Paused)"
        return image
    }
}
