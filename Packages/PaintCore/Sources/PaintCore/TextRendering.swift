// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import CoreText
import Foundation

/// Text with the pixels it was drawn as.
public struct RenderedText: Equatable, Sendable {
    public let text: TextContent
    /// Only as large as the visible parts, already scaled and turned.
    public let bitmap: Bitmap
    /// Where the text's origin is, measured from the bitmap's top-left corner.
    let anchor: PixelPoint
    /// The size of the lines in the text's own space, before it is scaled.
    public let frame: CGSize

    /// Draws text whose origin is at a canvas position. The position only matters if the
    /// text is too large for one bitmap. It then leaves out what no canvas could show.
    init(_ text: TextContent, at position: PixelPoint) {
        let layout = TextLayout(text)
        self.text = text
        frame = layout.size

        // Everything the text might touch, measured from its origin.
        var area = PixelRect(covering: layout.inkBounds(text).applying(text.orientation).limited)
        if let shadow = text.shadow {
            let offset = CGPoint(x: shadow.x, y: shadow.y).applying(text.orientation)
            let reach = abs(shadow.blur) * text.scale * 2
            area = area.union(PixelRect(covering: CGRect(
                x: CGFloat(area.x) + offset.x - reach, y: CGFloat(area.y) + offset.y - reach,
                width: CGFloat(area.width) + 2 * reach, height: CGFloat(area.height) + 2 * reach).limited))
        }
        area = PixelRect(x: area.x - 2, y: area.y - 2, width: area.width + 4, height: area.height + 4)
        area = Self.limited(area, at: position)

        var pixels = Bitmap(width: max(area.width, 1), height: max(area.height, 1))
        if !area.isEmpty {
            pixels.draw { context in
                context.translateBy(x: -CGFloat(area.x), y: -CGFloat(area.y))
                layout.draw(text, in: context)
            }
        }
        if let ink = pixels.visibleBounds, let trimmed = pixels.cropped(to: ink) {
            bitmap = trimmed
            anchor = PixelPoint(x: -area.x - ink.x, y: -area.y - ink.y)
        } else {
            bitmap = Bitmap(width: 1, height: 1)
            anchor = PixelPoint(x: 0, y: 0)
        }
    }
}

extension RenderedText {
    /// The part of an area, measured from the text's origin, that fits in one bitmap. If not
    /// everything does, it starts at the canvas's top-left corner.
    static func limited(_ area: PixelRect, at position: PixelPoint) -> PixelRect {
        if PixelSize(width: area.width, height: area.height).isSupported { return area }
        let side = 30_000
        var result = area.intersection(PixelRect(x: -position.x, y: -position.y, width: side, height: side))
        result.height = min(result.height, (1 << 28) / max(result.width, 1))
        return result
    }

    /// Text as it was drawn before, which this Mac may not have the fonts for.
    init(saved text: TextContent, bitmap: Bitmap, anchor: PixelPoint, frame: CGSize) {
        self.text = text
        self.bitmap = bitmap
        self.anchor = anchor
        self.frame = frame
    }
}

extension TextContent {
    /// Where a line is drawn, measured down from the text's origin.
    public struct LinePosition: Equatable, Sendable {
        /// The line's first character, counted in UTF-16 units.
        public let start: Int
        /// Where the letters stand.
        public let baseline: CGFloat
        /// The end of the letters that reach lowest.
        public let bottom: CGFloat
    }

    /// The size and lines of the text, before it is scaled or turned.
    public var measured: (size: CGSize, lines: [LinePosition]) {
        let layout = TextLayout(self)
        return (layout.size, layout.positions)
    }

    /// The fonts that aren't installed. Drawing the text again replaces them.
    public var missingFonts: [String] {
        Set(runs.map(\.style.fontName)).filter { name in
            let font = CTFontCreateWithName(name as CFString, 12, nil)
            return ![CTFontCopyPostScriptName(font), CTFontCopyFullName(font), CTFontCopyFamilyName(font)]
                .contains { ($0 as String).caseInsensitiveCompare(name) == .orderedSame }
        }.sorted()
    }

    /// How much larger the text is drawn than its own measurements.
    fileprivate var scale: Double {
        sqrt(abs(orientation.a * orientation.d - orientation.b * orientation.c))
    }

    fileprivate var attributedString: NSAttributedString {
        let result = NSMutableAttributedString()
        for run in runs {
            let style = run.style
            var attributes: [CFString: Any] = [
                kCTFontAttributeName: CTFontCreateWithName(
                    style.fontName as CFString, min(max(style.fontSize, 0.1), 10_000), nil),
                kCTForegroundColorAttributeName: style.color.cgColor,
            ]
            if style.isUnderlined { attributes[kCTUnderlineStyleAttributeName] = CTUnderlineStyle.single.rawValue }
            if let kerning = style.kerning { attributes[kCTKernAttributeName] = kerning }
            if let ligatures = style.ligatures { attributes[kCTLigatureAttributeName] = ligatures }
            if style.baselineOffset != 0 { attributes[kCTBaselineOffsetAttributeName] = style.baselineOffset }
            result.append(NSAttributedString(
                string: run.text,
                attributes: Dictionary(uniqueKeysWithValues: attributes.map {
                    (NSAttributedString.Key($0.key as String), $0.value)
                })))
        }
        return result
    }

    fileprivate var paragraphStyle: CTParagraphStyle {
        var alignment: CTTextAlignment = switch alignment {
        case .natural: .natural
        case .left: .left
        case .center: .center
        case .right: .right
        case .justified: .justified
        }
        var lineHeight = CGFloat(min(max(lineSpacing, 0.1), 100))
        return withUnsafePointer(to: &alignment) { alignment in
            withUnsafePointer(to: &lineHeight) { lineHeight in
                let settings = [
                    CTParagraphStyleSetting(
                        spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: alignment),
                    CTParagraphStyleSetting(
                        spec: .lineHeightMultiple, valueSize: MemoryLayout<CGFloat>.size, value: lineHeight),
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }
    }
}

/// Lines of text, broken and positioned, in the text's own space.
private struct TextLayout {
    private struct Line {
        let line: CTLine
        /// The left end of the line that the letters stand on.
        let origin: CGPoint
    }

    private var lines: [Line] = []
    private(set) var size = CGSize.zero
    var positions: [TextContent.LinePosition] {
        lines.map { line in
            var descent: CGFloat = 0
            CTLineGetTypographicBounds(line.line, nil, &descent, nil)
            return .init(
                start: CTLineGetStringRange(line.line).location, baseline: line.origin.y,
                bottom: line.origin.y + descent)
        }
    }

    /// Far more than fits on any canvas.
    private static let unlimited: CGFloat = 1_000_000

    init(_ text: TextContent) {
        let string = NSMutableAttributedString(attributedString: text.attributedString)
        guard string.length > 0 else { return }
        string.addAttribute(
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String), value: text.paragraphStyle,
            range: NSRange(location: 0, length: string.length))
        let framesetter = CTFramesetterCreateWithAttributedString(string)
        var width = Self.unlimited
        if let box = text.boxWidth, box.isFinite {
            width = min(max(box, 1), Self.unlimited)
        } else {
            // Alignment needs a width, so use the longest line's.
            let longest = Self.lines(framesetter, width: width)
                .map { CTLineGetTypographicBounds($0.line, nil, nil, nil) }.max() ?? 0
            width = longest.rounded(.up) + 1
        }
        lines = Self.lines(framesetter, width: width)
        var descent: CGFloat = 0
        if let last = lines.last {
            CTLineGetTypographicBounds(last.line, nil, &descent, nil)
            size = CGSize(width: width, height: last.origin.y + descent)
        }
    }

    private static func lines(_ framesetter: CTFramesetter, width: CGFloat) -> [Line] {
        let box = CGRect(x: 0, y: 0, width: width, height: unlimited)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(), CGPath(rect: box, transform: nil), nil)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(), &origins)
        // Core Text measures from the bottom.
        return zip(lines, origins).map { Line(line: $0, origin: CGPoint(x: $1.x, y: unlimited - $1.y)) }
    }

    /// An area that is certain to include every letter, underline and outline.
    func inkBounds(_ text: TextContent) -> CGRect {
        var result = CGRect.null
        for line in lines {
            for bounds in [
                CTLineGetBoundsWithOptions(line.line, []),
                CTLineGetBoundsWithOptions(line.line, .useGlyphPathBounds),
            ] where !bounds.isNull && !bounds.isInfinite {
                result = result.union(CGRect(
                    x: line.origin.x + bounds.minX, y: line.origin.y - bounds.maxY,
                    width: bounds.width, height: bounds.height))
            }
        }
        guard !result.isNull else { return .zero }
        let margin = text.runs.map { $0.style.fontSize * 0.3 + abs($0.style.baselineOffset) }.max() ?? 0
        return result.insetBy(dx: -margin - (text.outline?.width ?? 0), dy: -margin - (text.outline?.width ?? 0))
    }

    /// Draws the text with its origin at the context's.
    func draw(_ text: TextContent, in context: CGContext) {
        context.setShouldAntialias(text.isSmooth)
        context.setShouldSmoothFonts(false)
        if let shadow = text.shadow {
            // Shadows ignore the context's transform, and measure upwards.
            var offset = CGPoint(x: shadow.x, y: shadow.y).applying(text.orientation)
            if !text.isSmooth { offset = CGPoint(x: offset.x.rounded(), y: offset.y.rounded()) }
            context.setShadow(
                offset: CGSize(width: offset.x, height: -offset.y), blur: abs(shadow.blur) * text.scale,
                color: shadow.color.cgColor)
            // One shadow for everything, so that letters don't cast it on each other.
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        context.concatenate(text.orientation)
        if let outline = text.outline, outline.width > 0 {
            context.addPath(letters())
            context.setStrokeColor(outline.color.cgColor)
            // Half of it is behind the letters.
            context.setLineWidth(outline.width * 2)
            context.setLineJoin(.round)
            context.strokePath()
        }
        for line in lines {
            context.saveGState()
            context.translateBy(x: line.origin.x, y: line.origin.y)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(line.line, context)
            context.restoreGState()
        }
        if text.shadow != nil { context.endTransparencyLayer() }
    }

    /// The shapes of all letters. Emoji are pictures, so they have none.
    private func letters() -> CGPath {
        let result = CGMutablePath()
        for line in lines {
            for run in CTLineGetGlyphRuns(line.line) as! [CTRun] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let font = attributes[kCTFontAttributeName] as! CTFont
                let count = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(), &glyphs)
                CTRunGetPositions(run, CFRange(), &positions)
                for (glyph, position) in zip(glyphs, positions) {
                    var place = CTRunGetTextMatrix(run).concatenating(CGAffineTransform(
                        a: 1, b: 0, c: 0, d: -1,
                        tx: line.origin.x + position.x, ty: line.origin.y - position.y))
                    if let shape = CTFontCreatePathForGlyph(font, glyph, &place) { result.addPath(shape) }
                }
            }
        }
        return result
    }
}

extension CGRect {
    /// Small enough to be turned into whole numbers.
    fileprivate var limited: CGRect {
        let limit = CGRect(x: -1e7, y: -1e7, width: 2e7, height: 2e7)
        let result = intersection(limit)
        return result.isNull ? .zero : result
    }
}

// MARK: Text layers

extension Layer {
    /// A text layer with the text's origin at a canvas position.
    public init(name: String, text: TextContent, at position: PixelPoint) {
        self.init(name: name, content: .raster(Bitmap(width: 1, height: 1)))
        place(text, at: position)
    }

    /// The text, if this is a text layer.
    public var text: TextContent? {
        if case .text(let rendered) = content { rendered.text } else { nil }
    }

    /// Where the text's origin is on the canvas, if this is a text layer.
    public var textPosition: PixelPoint? {
        guard case .text(let rendered) = content else { return nil }
        let point = transform.canvasPoint(
            at: CGPoint(x: rendered.anchor.x, y: rendered.anchor.y), size: rendered.bitmap.size)
        return PixelPoint(limiting: point)
    }

    /// The corners of the text's lines on the canvas, going around them from the top left.
    public var textCorners: [CGPoint]? {
        guard case .text(let rendered) = content, let position = textPosition else { return nil }
        let size = rendered.frame
        return [(0, 0), (size.width, 0), (size.width, size.height), (0, size.height)].map {
            let corner = CGPoint(x: $0.0, y: $0.1).applying(rendered.text.orientation)
            return CGPoint(x: corner.x + CGFloat(position.x), y: corner.y + CGFloat(position.y))
        }
    }

    /// Replaces the text of a text layer. Its origin stays where it is.
    public mutating func setText(_ text: TextContent) {
        guard let position = textPosition else { return }
        place(text, at: position)
    }

    /// Scales, turns, flips or moves a text layer on the canvas, by drawing its text again.
    /// The text's origin moves to the nearest whole pixel.
    public mutating func transformText(by change: CGAffineTransform) {
        guard var text, let position = textPosition else { return }
        if (change.a, change.b, change.c, change.d) == (1, 0, 0, 1) {
            // Moving text doesn't need its fonts.
            let moved = PixelPoint(limiting: CGPoint(x: position.x, y: position.y).applying(change))
            transform = transform.moved(x: Double(moved.x - position.x), y: Double(moved.y - position.y))
            return
        }
        text.orientation = text.orientation.concatenating(change)
        place(text, at: PixelPoint(limiting: CGPoint(x: position.x, y: position.y).applying(change)))
    }

    /// Turns the layer's own transform into a change to its text, so that it is drawn sharply.
    mutating func applyTransformToText() {
        guard case .text(let rendered) = content, transform.wholePixelOffset == nil, let position = textPosition
        else { return }
        var text = rendered.text
        text.orientation = text.orientation.concatenating(transform.linear)
        place(text, at: position)
    }

    private mutating func place(_ text: TextContent, at position: PixelPoint) {
        let rendered = RenderedText(text, at: position)
        content = .text(rendered)
        transform = LayerTransform(
            x: Double(position.x - rendered.anchor.x), y: Double(position.y - rendered.anchor.y))
    }
}

extension PixelPoint {
    fileprivate init(limiting point: CGPoint) {
        func whole(_ value: CGFloat) -> Int { value.isFinite ? Int(min(max(value, -1e7), 1e7).rounded()) : 0 }
        self.init(x: whole(point.x), y: whole(point.y))
    }
}

extension PaintDocument {
    /// Turns a text layer into pixels that tools can draw on. Returns false if it isn't a
    /// text layer, or it's locked.
    @discardableResult
    public mutating func rasterize(_ id: Layer.ID) -> Bool {
        guard let i = index(of: id), layers[i].text != nil, !layers[i].isLocked else { return false }
        let canvas = size
        update(id) {
            $0.content = .raster($0.bitmap)
            $0 = $0.covering(canvas)
        }
        return true
    }
}
