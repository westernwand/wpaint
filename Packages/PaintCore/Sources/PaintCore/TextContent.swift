// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics

/// Text that can still be edited, with everything that decides how it looks.
///
/// Its measurements are in the text's own space: one unit is a canvas pixel until the text
/// is scaled. The origin is the top-left corner of the first line, and y grows downwards.
public struct TextContent: Hashable, Sendable {
    public struct Style: Hashable, Sendable {
        /// The font's PostScript name. A font that isn't installed is replaced when drawing,
        /// but its name is kept.
        public var fontName: String
        public var fontSize: Double
        public var color: Pixel
        public var isUnderlined = false
        /// Extra space after each letter. Nil uses the font's own kerning.
        public var kerning: Double?
        /// 0 for none, 1 for the usual ones and 2 for all. Nil leaves it to the font.
        public var ligatures: Int?
        /// How far the letters are raised.
        public var baselineOffset = 0.0

        public init(fontName: String = "Helvetica", fontSize: Double = 16, color: Pixel = .black) {
            self.fontName = fontName
            self.fontSize = fontSize
            self.color = color
        }
    }

    /// A piece of text in one style. It can contain line breaks.
    public struct Run: Hashable, Sendable {
        public var text: String
        public var style: Style

        public init(_ text: String, _ style: Style = Style()) {
            self.text = text
            self.style = style
        }
    }

    public enum Alignment: String, CaseIterable, Sendable {
        /// Left or right, depending on the language.
        case natural
        case left, center, right, justified
    }

    /// A line around the outside of the letters, behind them.
    public struct Outline: Hashable, Sendable {
        public var color: Pixel
        public var width: Double

        public init(color: Pixel, width: Double) {
            self.color = color
            self.width = width
        }
    }

    public struct Shadow: Hashable, Sendable {
        public var color: Pixel
        /// To the right.
        public var x: Double
        /// Downwards.
        public var y: Double
        public var blur: Double

        public init(color: Pixel, x: Double, y: Double, blur: Double) {
            self.color = color
            self.x = x
            self.y = y
            self.blur = blur
        }
    }

    public var runs: [Run]
    public var alignment = Alignment.natural
    /// 1 is the font's own line height.
    public var lineSpacing = 1.0
    /// Lines wrap at this width. Nil only breaks them at line breaks.
    public var boxWidth: Double?
    /// Soft edges, or only whole pixels.
    public var isSmooth = true
    public var outline: Outline?
    public var shadow: Shadow?

    /// How the text is scaled, turned and flipped, around its origin. The letters are drawn
    /// with it, so they stay sharp. It never moves anything: that is the layer's job.
    public var orientation: CGAffineTransform {
        didSet { orientation = Self.usable(orientation) ?? oldValue }
    }

    public init(runs: [Run], orientation: CGAffineTransform = .identity) {
        self.runs = runs
        self.orientation = Self.usable(orientation) ?? .identity
    }

    public init(_ text: String, _ style: Style = Style()) {
        self.init(runs: [Run(text, style)])
    }

    /// The text without its styles.
    public var string: String { runs.map(\.text).joined() }

    /// Without a position, or nil if it would squash the text to nothing.
    private static func usable(_ transform: CGAffineTransform) -> CGAffineTransform? {
        var result = transform
        (result.tx, result.ty) = (0, 0)
        let area = result.a * result.d - result.b * result.c
        guard [result.a, result.b, result.c, result.d].allSatisfy(\.isFinite), area.isFinite, abs(area) > 1e-9
        else { return nil }
        return result
    }
}
