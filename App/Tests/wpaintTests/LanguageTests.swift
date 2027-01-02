// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import PaintCore
import Testing
@testable import wpaint

/// Text in other scripts, which mostly need other fonts than the chosen one.
nonisolated struct Sample: CustomTestStringConvertible, Sendable {
    let name: String
    let text: String
    var testDescription: String { name }

    static let all = [
        Sample(name: "Cyrillic", text: "Съешь ещё этих мягких французских булок"),
        Sample(name: "Greek", text: "Ξεσκεπάζω την ψυχοφθόρα βδελυγμία"),
        Sample(name: "Vietnamese", text: "Tiếng Việt có nhiều dấu thanh đặc biệt"),
        Sample(name: "Japanese", text: "いろはにほへと、ちりぬるを。漢字とカタカナ"),
        Sample(name: "Chinese", text: "我能吞下玻璃而不伤身体，這是繁體字"),
        Sample(name: "Korean", text: "키스의 고유조건은 입술끼리 만나야 하고"),
        Sample(name: "Thai", text: "เป็นมนุษย์สุดประเสริฐเลิศคุณค่า"),
        Sample(name: "Hindi", text: "ऋषियों को सताने वाले दुष्ट राक्षसों"),
        Sample(name: "Hebrew", text: "דג סקרן שט בים מאוכזב ולפתע מצא חברה"),
        Sample(name: "Arabic", text: "نص حكيم له سر قاطع وذو شأن عظيم"),
        Sample(name: "Mixed directions", text: "wpaint שלום 123 عربي end"),
        Sample(name: "Emoji", text: "🎨 👍🏽 🇯🇵 👨‍👩‍👧 ❤️ 1️⃣ 🏳️‍🌈 end"),
    ]
}

@Suite(.serialized)
struct LanguageTests {
    private static let size = PixelSize(width: 700, height: 500)

    @Test func textStartsOnTheSideOfItsFirstLetter() {
        #expect("שלום abc".startsRightToLeft && "123 (عربي".startsRightToLeft && "\u{200f}abc".startsRightToLeft)
        #expect(!"abc שלום".startsRightToLeft && !"123".startsRightToLeft && !"".startsRightToLeft)
        #expect(!"日本 שלום".startsRightToLeft)
    }

    /// Types a sample, and checks that finishing it moves nothing.
    @Test(arguments: Sample.all, [nil, 150.0])
    func textStaysInPlace(sample: Sample, boxWidth: Double?) throws {
        try check(sample, boxWidth: boxWidth, alignment: .natural)
    }

    @Test(arguments: TextContent.Alignment.allCases, [nil, 150.0])
    func alignedTextStaysInPlace(alignment: TextContent.Alignment, boxWidth: Double?) throws {
        for sample in Sample.all where ["Cyrillic", "Hebrew"].contains(sample.name) {
            try check(sample, boxWidth: boxWidth, alignment: alignment)
        }
    }

    private func check(_ sample: Sample, boxWidth: Double?, alignment: TextContent.Alignment) throws {
        let document = makeDocument(PaintDocument(size: Self.size))
        let settings = makeSettings(.text)
        settings.textStyle = .init(fontSize: 20)
        let canvas = DocumentWindowController(document: document, settings: settings).canvas
        let tools = canvas.tools
        #expect(tools.mouseDown(at: CGPoint(x: 60, y: 60)))
        tools.mouseUp()
        let editor = try #require(tools.textEditor)
        editor.textView.insertText(
            sample.text + "\n" + sample.text.prefix(9) + "\nabc", replacementRange: NSRange(location: 0, length: 0))
        tools.changeText("Alignment") { $0.alignment = alignment }
        if let boxWidth { tools.changeText("Box Width") { $0.boxWidth = boxWidth } }

        // Each line starts with the same character, at the same height.
        let layout = try #require(editor.textView.layoutManager)
        var starts: [Int] = [], baselines: [CGFloat] = [], i = 0
        while i < layout.numberOfGlyphs {
            var range = NSRange()
            let rect = layout.lineFragmentRect(forGlyphAt: i, effectiveRange: &range)
            starts.append(layout.characterIndexForGlyph(at: i))
            baselines.append(rect.minY + layout.location(forGlyphAt: i).y)
            i = NSMaxRange(range)
        }
        let lines = editor.content.measured.lines
        #expect(starts == lines.map(\.start), "lines wrap at the same places")
        for (a, b) in zip(baselines, lines.map(\.baseline)) { #expect(abs(a - b) < 1) }

        // The pixels are in the same place, sideways too.
        let bounds = editor.textView.bounds.insetBy(dx: -10, dy: -10)
        editor.textView.insertionPointColor = .clear
        let picture = try #require(editor.textView.bitmapImageRepForCachingDisplay(in: bounds))
        editor.textView.cacheDisplay(in: bounds, to: picture)
        let shown = try ImageFile.decode(try #require(picture.tiffRepresentation))
        let scale = Double(shown.width) / bounds.width
        let ink = try #require(shown.visibleBounds)
        let origin = editor.textView.convert(bounds.origin, to: canvas)
        tools.finishPending()
        let layer = document.contents.activeLayer, drawn = layer.canvasBounds
        #expect(layer.text?.string == sample.text + "\n" + sample.text.prefix(9) + "\nabc")
        #expect(layer.text?.missingFonts == [])
        // Look at each line by itself, as a short one can be on the other side.
        for (n, line) in lines.enumerated() {
            let top = Double(layer.textPosition!.y) + (n == 0 ? 0 : lines[n - 1].bottom), bottom = Double(layer.textPosition!.y) + line.bottom
            func edges(_ image: Bitmap, scale: Double, x: Double, y: Double) -> (left: Double, right: Double)? {
                let first = max(Int(((top + 2 - y) * scale).rounded()), 0)
                let last = min(Int(((bottom - 2 - y) * scale).rounded()), image.height)
                let row = PixelRect(x: 0, y: first, width: image.width, height: last - first)
                guard let ink = image.cropped(to: row)?.visibleBounds else { return nil }
                return (Double(ink.x) / scale + x, Double(ink.maxX) / scale + x)
            }
            let before = try #require(edges(shown, scale: scale, x: origin.x, y: origin.y))
            let after = try #require(edges(layer.bitmap, scale: 1, x: Double(drawn.x), y: Double(drawn.y)))
            #expect(abs(before.left - after.left) <= 1.5 && abs(before.right - after.right) <= 1.5, "line \(n + 1)")
        }
        #expect(abs(Double(ink.y) / scale + origin.y - Double(drawn.y)) <= 1.5, "top")
        #expect(abs(Double(ink.maxY) / scale + origin.y - Double(drawn.maxY)) <= 1.5, "bottom")

        // Saving and opening keeps every character.
        let other = ImageDocument()
        try other.read(from: document.fileWrapper(ofType: ""), ofType: "")
        #expect(other.contents.activeLayer == layer)
        if let folder = ProcessInfo.processInfo.environment["WPAINT_PICTURES"] {
            let url = URL(filePath: folder).appending(path: "\(sample.name)-\(alignment)-\(boxWidth == nil ? "line" : "box")")
            try picture.representation(using: .png, properties: [:])?.write(to: url.appendingPathExtension("typing.png"))
            try ImageFile.encode(layer.bitmap, as: .png).write(to: url.appendingPathExtension("finished.png"))
        }
    }
}
