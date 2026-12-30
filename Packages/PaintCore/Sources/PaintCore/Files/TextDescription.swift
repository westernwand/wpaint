// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics

/// A text layer's text in `document.json`. Its pixels are in the layer's PNG, so that it
/// looks the same on a Mac without its fonts. Whatever is at its default is left out.
struct TextDescription: Codable {
    struct Run: Codable {
        var text: String
        var font: String
        var size: Double
        var color: String
        var underline: Bool?
        var kerning: Double?
        var ligatures: Int?
        var baselineOffset: Double?
    }

    struct Outline: Codable {
        var color: String
        var width: Double
    }

    struct Shadow: Codable {
        var color: String
        var x: Double
        var y: Double
        var blur: Double
    }

    var runs: [Run]
    var alignment: String?
    var lineSpacing: Double?
    var boxWidth: Double?
    /// False for text without soft edges.
    var smooth: Bool?
    var outline: Outline?
    var shadow: Shadow?
    /// The first four values of an affine transform: a, b, c and d.
    var orientation: [Double]?
    /// Where the text's origin is in the PNG. It can be outside.
    var originX: Int
    var originY: Int
    /// The size of the text's lines before they are scaled or turned.
    var width: Double
    var height: Double

    init(_ rendered: RenderedText) {
        let text = rendered.text
        runs = text.runs.map { run in
            let style = run.style
            return Run(
                text: run.text, font: style.fontName, size: limited(style.fontSize),
                color: style.color.hex, underline: style.isUnderlined ? true : nil,
                kerning: style.kerning.map(limited), ligatures: style.ligatures,
                baselineOffset: style.baselineOffset == 0 ? nil : limited(style.baselineOffset))
        }
        alignment = text.alignment == .natural ? nil : text.alignment.rawValue
        lineSpacing = text.lineSpacing == 1 ? nil : limited(text.lineSpacing)
        boxWidth = text.boxWidth.map(limited)
        smooth = text.isSmooth ? nil : false
        outline = text.outline.map { Outline(color: $0.color.hex, width: limited($0.width)) }
        shadow = text.shadow.map {
            Shadow(color: $0.color.hex, x: limited($0.x), y: limited($0.y), blur: limited($0.blur))
        }
        let turn = text.orientation
        orientation = turn == .identity ? nil : [turn.a, turn.b, turn.c, turn.d].map { Double($0) }
        originX = rendered.anchor.x
        originY = rendered.anchor.y
        width = limited(rendered.frame.width)
        height = limited(rendered.frame.height)
    }

    /// The text with the pixels it was saved with.
    func rendered(_ bitmap: Bitmap) -> RenderedText {
        var text = TextContent(runs: runs.map { run in
            var style = TextContent.Style(
                fontName: run.font, fontSize: limited(run.size), color: Pixel(hex: run.color) ?? .black)
            style.isUnderlined = run.underline ?? false
            style.kerning = run.kerning.map(limited)
            style.ligatures = run.ligatures
            style.baselineOffset = limited(run.baselineOffset ?? 0)
            return TextContent.Run(run.text, style)
        })
        text.alignment = alignment.flatMap(TextContent.Alignment.init) ?? .natural
        text.lineSpacing = limited(lineSpacing ?? 1)
        text.boxWidth = boxWidth.map(limited)
        text.isSmooth = smooth ?? true
        text.outline = outline.map { .init(color: Pixel(hex: $0.color) ?? .black, width: limited($0.width)) }
        text.shadow = shadow.map {
            .init(color: Pixel(hex: $0.color) ?? .black, x: limited($0.x), y: limited($0.y), blur: limited($0.blur))
        }
        if let turn = orientation?.map(limited), turn.count == 4 {
            text.orientation = CGAffineTransform(a: turn[0], b: turn[1], c: turn[2], d: turn[3], tx: 0, ty: 0)
        }
        return RenderedText(
            saved: text, bitmap: bitmap,
            anchor: PixelPoint(x: Int(limited(Double(originX))), y: Int(limited(Double(originY)))),
            frame: CGSize(width: limited(width), height: limited(height)))
    }
}

/// A number that JSON can hold and drawing can use, whatever a damaged file says.
private func limited(_ value: Double) -> Double {
    value.isNaN ? 0 : min(max(value, -1e7), 1e7)
}

extension Pixel {
    /// Such as "#ff8000", or "#ff800080" if it's see-through.
    fileprivate var hex: String {
        let c = components
        return "#" + (c.alpha == 255 ? [c.red, c.green, c.blue] : [c.red, c.green, c.blue, c.alpha])
            .map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
    }

    fileprivate init?(hex: String) {
        let digits = hex.dropFirst()
        guard hex.first == "#", digits.count == 6 || digits.count == 8, digits.allSatisfy(\.isHexDigit),
            var value = UInt32(digits, radix: 16)
        else { return nil }
        if digits.count == 6 { value = value << 8 | 255 }
        self.init(
            red: UInt8(value >> 24), green: UInt8(value >> 16 & 255), blue: UInt8(value >> 8 & 255),
            alpha: UInt8(value & 255))
    }
}
