// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Testing
@testable import PaintCore

private let red = Pixel(red: 255, green: 0, blue: 0)
private let blue = Pixel(red: 0, green: 0, blue: 255)
private let canvas = PixelSize(width: 200, height: 120)

private func textLayer(_ string: String = "Hi", size: Double = 24, x: Int = 20, y: Int = 30) -> Layer {
    Layer(name: "Text", text: TextContent(string, .init(fontSize: size, color: red)), at: PixelPoint(x: x, y: y))
}

private func document(_ layer: Layer) -> PaintDocument {
    PaintDocument(size: canvas, layers: [Layer(name: "Background", content: .raster(Bitmap(size: canvas))), layer])!
}

/// The canvas area with something visible on it.
private func ink(_ layer: Layer) throws -> PixelRect {
    try #require(Compositor.flatten(document(layer)).visibleBounds)
}

private func isClose(_ a: PixelRect, _ b: PixelRect, by limit: Int = 2) -> Bool {
    abs(a.x - b.x) <= limit && abs(a.y - b.y) <= limit
        && abs(a.maxX - b.maxX) <= limit && abs(a.maxY - b.maxY) <= limit
}

@Test func textIsDrawnBelowAndRightOfItsPosition() throws {
    let layer = textLayer()
    let area = try ink(layer)
    #expect(area == layer.canvasBounds, "the layer is only as large as its text")
    #expect(area.x >= 18 && area.x < 26)
    #expect(area.y >= 30 && area.maxY < 60)
    #expect(layer.textPosition == PixelPoint(x: 20, y: 30))
    #expect(layer.text?.string == "Hi")
}

@Test func editingTextKeepsItsPlace() {
    var layer = textLayer()
    layer.setText(TextContent("Something longer", .init(fontSize: 12)))
    #expect(layer.textPosition == PixelPoint(x: 20, y: 30))
    layer.setText(TextContent(""))
    #expect(layer.textPosition == PixelPoint(x: 20, y: 30), "even when it's empty")
    #expect(layer.bitmap.visibleBounds == nil)
    layer.setText(TextContent("Hi", .init(fontSize: 24, color: red)))
    #expect(layer.content == textLayer().content)
    #expect(layer.transform == textLayer().transform)
}

@Test func textWrapsInItsBox() {
    var text = TextContent("one two three four", .init(fontSize: 20))
    let oneLine = RenderedText(text, at: PixelPoint(x: 0, y: 0))
    text.boxWidth = 60
    let wrapped = RenderedText(text, at: PixelPoint(x: 0, y: 0))
    #expect(wrapped.frame.width == 60)
    #expect(wrapped.frame.height > oneLine.frame.height * 2)
    #expect(wrapped.bitmap.width <= 64)
    text.lineSpacing = 2
    #expect(RenderedText(text, at: PixelPoint(x: 0, y: 0)).frame.height > wrapped.frame.height * 1.5)
}

@Test func alignmentMovesShortLines() throws {
    // The short line is the lower half.
    func shortLine(_ alignment: TextContent.Alignment) throws -> PixelRect {
        var text = TextContent("wwwwwwww\ni", .init(fontSize: 20))
        text.alignment = alignment
        let rendered = RenderedText(text, at: PixelPoint(x: 0, y: 0))
        let height = rendered.bitmap.height
        let lower = PixelRect(x: 0, y: height / 2, width: rendered.bitmap.width, height: height - height / 2)
        return try #require(rendered.bitmap.cropped(to: lower)?.visibleBounds)
    }
    let left = try shortLine(.left), center = try shortLine(.center), right = try shortLine(.right)
    #expect(left.x + 20 < center.x && center.x + 20 < right.x)
}

@Test func unsmoothedTextHasNoSoftEdges() {
    func alphas(_ isSmooth: Bool) -> Set<UInt8> {
        var text = TextContent("Soft edges", .init(fontSize: 18))
        text.isSmooth = isSmooth
        text.orientation = CGAffineTransform(rotationAngle: 0.3)
        text.outline = .init(color: blue, width: 1)
        text.shadow = .init(color: red, x: 1.5, y: 2.5, blur: 0)
        let bitmap = RenderedText(text, at: PixelPoint(x: 0, y: 0)).bitmap
        var result: Set<UInt8> = []
        for y in 0..<bitmap.height { for x in 0..<bitmap.width { result.insert(bitmap[x, y].a) } }
        return result
    }
    #expect(alphas(false) == [0, 255])
    #expect(alphas(true).count > 10)
}

@Test func outlineAndShadowSurroundTheText() throws {
    let plain = try ink(textLayer())
    var layer = textLayer()
    var text = try #require(layer.text)
    text.outline = .init(color: blue, width: 3)
    layer.setText(text)
    let outlined = try ink(layer)
    #expect(isClose(outlined, PixelRect(x: plain.x - 3, y: plain.y - 3, width: plain.width + 6, height: plain.height + 6)))

    text.outline = nil
    text.shadow = .init(color: blue, x: 10, y: 6, blur: 0)
    layer.setText(text)
    let shadowed = try ink(layer)
    #expect(isClose(shadowed, PixelRect(x: plain.x, y: plain.y, width: plain.width + 10, height: plain.height + 6)))
    let corner = Compositor.flatten(document(layer))[shadowed.maxX - 2, shadowed.maxY - 2]
    #expect(corner.b > corner.r, "the shadow is to the lower right")
}

@Test func outlinesFollowRaisedText() throws {
    var style = TextContent.Style(fontSize: 24, color: red)
    style.baselineOffset = 15
    var text = TextContent("x", style)
    let plain = try ink(Layer(name: "Text", text: text, at: PixelPoint(x: 50, y: 50)))
    text.outline = .init(color: blue, width: 2)
    let outlined = try ink(Layer(name: "Text", text: text, at: PixelPoint(x: 50, y: 50)))
    #expect(isClose(outlined, plain, by: 3))
}

@Test func scaledTextIsDrawnAgainInsteadOfStretched() throws {
    var layer = textLayer(size: 12)
    let before = try ink(layer)
    layer.transform.scaleX = 4
    layer.transform.scaleY = 4
    let stretched = try ink(layer)
    let sharp = layer.covering(canvas)
    #expect(sharp.transform.wholePixelOffset != nil)
    #expect(isClose(try ink(sharp), stretched, by: 4), "it stays in the same place")
    #expect(sharp.text?.string == "Hi" && sharp.text?.runs == layer.text?.runs)
    #expect(sharp.bitmap.width > before.width * 3)
    // Stretching would make every pixel a 4 by 4 block.
    let isBlocky = (0..<sharp.bitmap.width / 4 - 1).allSatisfy { x in
        (0..<sharp.bitmap.height).allSatisfy { sharp.bitmap[x * 4, $0] == sharp.bitmap[x * 4 + 1, $0] }
    }
    #expect(!isBlocky)
}

@Test func turningAndScalingBackGivesTheSameText() {
    let start = textLayer()
    var layer = start
    for _ in 0..<4 { layer.transformText(by: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 120, ty: 0)) }
    #expect(layer == start)
    layer.transformText(by: CGAffineTransform(scaleX: 2, y: 2))
    #expect(layer.textPosition == PixelPoint(x: 40, y: 60))
    layer.transformText(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
    #expect(layer == start)
}

@Test func unusableTransformsAreRefused() {
    var text = TextContent("Hi")
    for bad in [CGAffineTransform(scaleX: 0, y: 1), CGAffineTransform(scaleX: .nan, y: 1), CGAffineTransform(scaleX: .infinity, y: 1)] {
        text.orientation = bad
        #expect(text.orientation == .identity)
    }
    text.orientation = CGAffineTransform(a: 2, b: 0, c: 0, d: 2, tx: 5, ty: 5)
    #expect(text.orientation == CGAffineTransform(scaleX: 2, y: 2), "the position belongs to the layer")
}

@Test func hugeTextStaysWithinTheLimits() {
    // Wide but low, so that it's quick to draw.
    var layer = textLayer("Huge", x: -1, y: 10)
    layer.transformText(by: CGAffineTransform(scaleX: 1000, y: 1))
    #expect(layer.bitmap.size.isSupported && layer.bitmap.width > 20_000)
    #expect(layer.canvasBounds.x >= 0, "it starts where the canvas does")
    #expect(layer.textPosition == PixelPoint(x: -1000, y: 10))

    let area = PixelRect(x: -100, y: -100, width: 1_000_000, height: 1_000_000)
    let limited = RenderedText.limited(area, at: PixelPoint(x: -50, y: -70))
    #expect(PixelSize(width: limited.width, height: limited.height).isSupported)
    #expect(limited.x == 50 && limited.y == 70)
    #expect(RenderedText.limited(area, at: PixelPoint(x: 5_000, y: 5_000)).x == -100)
}

@Test func missingFontsKeepTheirName() throws {
    let layer = Layer(
        name: "Text", text: TextContent("Hi", .init(fontName: "NoSuchFont-Bold")), at: PixelPoint(x: 0, y: 0))
    #expect(layer.text?.runs[0].style.fontName == "NoSuchFont-Bold")
    #expect(layer.bitmap.visibleBounds != nil)
}

// MARK: In documents

@Test func toolsCantDrawOnText() {
    var document = document(textLayer())
    let before = document
    var wasCalled = false
    let area = document.draw { _ in wasCalled = true; return .empty }
    #expect(area == nil && !wasCalled)
    document.update(document.activeLayerID) { $0.modifyBitmap { $0.fill($0.bounds, with: blue) } }
    #expect(document == before)
}

@Test func editingTextUndoesAndRedoes() {
    let start = document(textLayer())
    var editor = DocumentEditor(start)
    editor.perform("Edit Text") {
        $0.update($0.activeLayerID) { $0.setText(TextContent("Other", .init(fontSize: 30))) }
    }
    let edited = editor.document
    editor.perform("Rasterize Layer") { $0.rasterize($0.activeLayerID) }
    #expect(editor.document.activeLayer.text == nil)
    editor.undo()
    #expect(editor.document == edited && editor.document.activeLayer.text?.string == "Other")
    editor.undo()
    #expect(editor.document == start)
    editor.redo()
    #expect(editor.document == edited)
    // Changes that leave the pixels alone count too.
    editor.perform("Edit Text") {
        $0.update($0.activeLayerID) { $0.setText(TextContent("Other ", .init(fontSize: 30))) }
    }
    #expect(editor.document.activeLayer.text?.string == "Other ")
}

@Test func rasterizingLooksTheSameAndCoversTheCanvas() {
    var document = document(textLayer())
    let before = Compositor.flatten(document)
    let id = document.activeLayerID
    document.update(id) { $0.isLocked = true }
    let whileLocked = document.rasterize(id)
    document.update(id) { $0.isLocked = false }
    let unlocked = document.rasterize(id), again = document.rasterize(id)
    #expect(!whileLocked && unlocked && !again)
    #expect(document.activeLayer.canvasBounds == document.bounds)
    #expect(Compositor.flatten(document) == before)
}

@Test func mergingAndFlatteningTurnTextIntoPixels() {
    var merged = document(textLayer())
    let before = Compositor.flatten(merged)
    var flat = merged
    merged.mergeDown(merged.activeLayerID)
    flat.flatten()
    for document in [merged, flat] {
        #expect(document.layers.count == 1 && document.activeLayer.text == nil)
        #expect(Compositor.flatten(document) == before)
    }
}

@Test(arguments: Turn.allCases)
func turningTheImageKeepsTextEditable(_ turn: Turn) throws {
    var turned = document(textLayer("Turn"))
    let expected = try #require(Compositor.flatten(turned).turned(turn).visibleBounds)
    turned.turn(turn)
    #expect(turned.activeLayer.text?.string == "Turn")
    #expect(isClose(try #require(Compositor.flatten(turned).visibleBounds), expected))
}

@Test func resizingAndCroppingTheImageKeepTextEditable() throws {
    var document = document(textLayer("Size"))
    let before = try #require(Compositor.flatten(document).visibleBounds)
    document.resizeImage(to: PixelSize(width: 400, height: 240), resampling: .nearest)
    let doubled = PixelRect(x: before.x * 2, y: before.y * 2, width: before.width * 2, height: before.height * 2)
    #expect(isClose(try #require(Compositor.flatten(document).visibleBounds), doubled, by: 3))
    document.crop(to: PixelRect(x: 10, y: 20, width: 300, height: 200))
    #expect(document.activeLayer.textPosition == PixelPoint(x: 30, y: 40))
    #expect(document.activeLayer.text?.string == "Size")
}

@Test func resizingTheCanvasFillsTheLowestPixelLayer() {
    var document = PaintDocument(
        size: canvas, layers: [textLayer(), Layer(name: "Pixels", content: .raster(Bitmap(size: canvas)))])!
    document.resizeCanvas(
        to: PixelSize(width: 220, height: 120), offset: PixelPoint(x: 5, y: 0), fill: blue)
    #expect(document.layers[0].textPosition == PixelPoint(x: 25, y: 30))
    #expect(document.layers[1].bitmap[219, 0] == blue && document.layers[1].bitmap[100, 60] == .clear)
}
