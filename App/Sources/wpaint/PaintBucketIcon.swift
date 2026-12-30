// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

extension NSImage {
    /// A tipped paint bucket with a drop falling from it, because SF Symbols has none. It
    /// takes the colour of the text around it, like the symbols.
    static let paintBucket: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let bucket = NSBezierPath()
            bucket.move(to: NSPoint(x: 7.6, y: 15))
            bucket.line(to: NSPoint(x: 13.8, y: 8.8))
            bucket.line(to: NSPoint(x: 8.6, y: 3.2))
            bucket.curve(
                to: NSPoint(x: 6.4, y: 3.2), controlPoint1: NSPoint(x: 8, y: 2.6), controlPoint2: NSPoint(x: 7, y: 2.6))
            bucket.line(to: NSPoint(x: 2, y: 7.6))
            bucket.curve(
                to: NSPoint(x: 2, y: 9.6), controlPoint1: NSPoint(x: 1.4, y: 8.2), controlPoint2: NSPoint(x: 1.4, y: 9))
            bucket.close()

            // The paint inside.
            NSGraphicsContext.saveGraphicsState()
            bucket.addClip()
            NSRect(x: 0, y: 0, width: 18, height: 8.8).fill()
            NSGraphicsContext.restoreGraphicsState()

            // The handle, from the rim.
            bucket.move(to: NSPoint(x: 9.2, y: 10.4))
            bucket.line(to: NSPoint(x: 4.6, y: 16.6))
            bucket.lineWidth = 1.3
            bucket.lineJoinStyle = .round
            bucket.lineCapStyle = .round
            bucket.stroke()

            let drop = NSBezierPath()
            drop.move(to: NSPoint(x: 15.4, y: 7.4))
            drop.curve(
                to: NSPoint(x: 15.4, y: 2.2), controlPoint1: NSPoint(x: 17.6, y: 4.4), controlPoint2: NSPoint(x: 17.4, y: 2.2))
            drop.curve(
                to: NSPoint(x: 15.4, y: 7.4), controlPoint1: NSPoint(x: 13.4, y: 2.2), controlPoint2: NSPoint(x: 13.2, y: 4.4))
            drop.fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
