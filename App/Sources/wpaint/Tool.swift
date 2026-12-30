// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// The tools in the palette, in the order they appear.
enum Tool: String, CaseIterable, Identifiable {
    case selection, floodSelection, brush, eraser, airbrush, fill, eyedropper
    case line, curve, rectangle, roundedRectangle, ellipse, text, zoom

    var id: Self { self }

    var name: String {
        switch self {
        case .selection: "Selection"
        case .floodSelection: "Flood Selection"
        case .brush: "Brush"
        case .eraser: "Eraser"
        case .airbrush: "Airbrush"
        case .fill: "Fill"
        case .eyedropper: "Eyedropper"
        case .line: "Line"
        case .curve: "Curve"
        case .rectangle: "Rectangle"
        case .roundedRectangle: "Rounded Rectangle"
        case .ellipse: "Ellipse"
        case .text: "Text"
        case .zoom: "Zoom"
        }
    }

    var icon: NSImage {
        symbolName.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) } ?? .paintBucket
    }

    /// Nil for the tool that has its own icon.
    var symbolName: String? {
        switch self {
        case .selection: "rectangle.dashed"
        case .floodSelection: "wand.and.sparkles"
        case .brush: "paintbrush.pointed"
        case .eraser: "eraser"
        case .airbrush: "aqi.medium"
        case .fill: nil
        case .eyedropper: "eyedropper"
        case .line: "line.diagonal"
        case .curve: "point.topleft.down.to.point.bottomright.curvepath"
        case .rectangle: "square"
        case .roundedRectangle: "app"
        case .ellipse: "circle"
        case .text: "textformat"
        case .zoom: "magnifyingglass"
        }
    }

    /// The key that chooses the tool while the canvas is active.
    var key: Character {
        switch self {
        case .selection: "s"
        case .floodSelection: "w"
        case .brush: "b"
        case .eraser: "e"
        case .airbrush: "a"
        case .fill: "f"
        case .eyedropper: "i"
        case .line: "l"
        case .curve: "c"
        case .rectangle: "r"
        case .roundedRectangle: "u"
        case .ellipse: "o"
        case .text: "t"
        case .zoom: "z"
        }
    }

    var usesWidth: Bool {
        switch self {
        case .brush, .eraser, .airbrush, .line, .curve, .rectangle, .roundedRectangle, .ellipse: true
        case .selection, .floodSelection, .fill, .eyedropper, .text, .zoom: false
        }
    }

    var selects: Bool { self == .selection || self == .floodSelection }

    var usesFillStyle: Bool { self == .rectangle || self == .roundedRectangle || self == .ellipse }

    var cursor: NSCursor {
        switch self {
        case .text: .iBeam
        case .zoom: .zoomIn
        default: .crosshair
        }
    }
}

/// How shapes are drawn.
enum FillStyle: String, CaseIterable, Identifiable {
    case outline = "Outline"
    case fill = "Fill"
    case both = "Both"

    var id: Self { self }
}
