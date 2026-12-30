// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// The moving dashed outline around a selection. Core Animation moves the dashes, so
/// the canvas doesn't have to be redrawn.
final class SelectionOverlay: NSView {
    private let light = CAShapeLayer()
    private let dark = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = false
        for shape in [light, dark] {
            shape.fillColor = nil
            shape.actions = ["path": NSNull(), "lineWidth": NSNull(), "lineDashPattern": NSNull()]
            layer!.addSublayer(shape)
        }
        light.strokeColor = .white
        dark.strokeColor = .black
        isHidden = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Shows an outline, or hides it. A plain one has no moving dashes.
    func show(_ path: CGPath?, zoom: CGFloat, isPlain: Bool = false) {
        guard let path else {
            isHidden = true
            dark.removeAllAnimations()
            return
        }
        // One point wide on screen at every zoom level.
        let width = 1 / zoom, dash = 4 / zoom
        let scale = (window?.backingScaleFactor ?? 2) * max(zoom, 1)
        for shape in [light, dark] {
            shape.path = path
            shape.lineWidth = width
            shape.contentsScale = scale
        }
        guard !isPlain else {
            dark.lineDashPattern = nil
            dark.removeAllAnimations()
            isHidden = false
            return
        }
        let dashChanged = dark.lineDashPattern?.first?.doubleValue != dash
        dark.lineDashPattern = [dash as NSNumber, dash as NSNumber]
        isHidden = false

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            dark.removeAllAnimations()
        } else if dashChanged || dark.animation(forKey: "march") == nil {
            let march = CABasicAnimation(keyPath: "lineDashPhase")
            march.fromValue = 0
            march.toValue = -2 * dash
            march.duration = 0.6
            march.repeatCount = .infinity
            dark.add(march, forKey: "march")
        }
    }
}
