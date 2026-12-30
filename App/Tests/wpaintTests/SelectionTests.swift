// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import PaintCore
import Testing
@testable import wpaint

private let blue = Pixel(red: 0, green: 0, blue: 255)
private let square = PixelRect(x: 5, y: 5, width: 5, height: 5)

/// A white layer with a red square from (5, 5) to (9, 9), below an empty layer. The white
/// one is active.
private struct Setup {
    let controller: DocumentWindowController
    let document: ImageDocument
    let settings: ToolSettings
    let redLayer: Layer.ID
    let emptyLayer: Layer.ID
    var canvas: CanvasView { controller.canvas }
    var tools: ToolController { canvas.tools }
    var layers: LayersModel { controller.layers }

    init() {
        var contents = PaintDocument(size: small)
        contents.draw { $0.fill(square, with: red); return square }
        redLayer = contents.activeLayerID
        contents.add(Layer(name: "Empty", content: .raster(Bitmap(size: small))))
        emptyLayer = contents.activeLayerID
        contents.activate(redLayer)
        document = makeDocument(contents)
        settings = makeSettings(.selection)
        settings.background = .white
        controller = DocumentWindowController(document: document, settings: settings)
    }

    func drag(_ start: (Double, Double), _ end: (Double, Double), modifiers: NSEvent.ModifierFlags = []) {
        guard tools.mouseDown(at: CGPoint(x: start.0 + 0.5, y: start.1 + 0.5), modifiers: modifiers) else { return }
        tools.mouseDragged(to: CGPoint(x: end.0 + 0.5, y: end.1 + 0.5), modifiers: modifiers)
        tools.mouseUp()
    }

    func bitmap(_ id: Layer.ID) -> Bitmap { document.contents.layers.first { $0.id == id }!.bitmap }
}

private func count(_ color: Pixel, in image: Bitmap) -> Int {
    var count = 0
    for y in 0..<image.height { for x in 0..<image.width where image[x, y] == color { count += 1 } }
    return count
}

@Suite(.serialized)
struct SelectionTests {
    // MARK: From one layer to another

    @Test(arguments: [false, true])
    func copyingToAnotherLayer(omitsBackground: Bool) throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let setup = Setup()
        setup.settings.selectionOmitsBackground = omitsBackground
        // The square with a white edge of one pixel.
        setup.drag((4, 4), (10, 10))
        #expect(setup.canvas.copySelection(to: pasteboard))
        let original = setup.bitmap(setup.redLayer)

        setup.layers.activate(setup.emptyLayer)
        let pixels = try #require(CanvasView.pixels(on: pasteboard))
        #expect(setup.tools.paste(pixels, at: CGPoint(x: 20, y: 10)))
        #expect(setup.bitmap(setup.redLayer) == original, "copying leaves the first layer alone")
        let pasted = setup.bitmap(setup.emptyLayer)
        #expect(pasted[21, 11] == red && count(red, in: pasted) == 25)
        #expect(pasted[20, 10] == (omitsBackground ? .clear : .white))
        #expect(count(.white, in: pasted) == (omitsBackground ? 0 : 24))

        // Moving what was pasted leaves nothing behind.
        setup.drag((23, 13), (24, 13))
        let moved = setup.bitmap(setup.emptyLayer)
        #expect(moved[20, 10] == .clear && moved[26, 11] == red && count(red, in: moved) == 25)
        #expect(count(.white, in: moved) == (omitsBackground ? 0 : 24))
        #expect(setup.bitmap(setup.redLayer) == original)

        #expect(setup.tools.confirmPending() && setup.bitmap(setup.emptyLayer) == moved)
        setup.document.undoManager?.undo()
        #expect(setup.bitmap(setup.emptyLayer) == Bitmap(size: small))
    }

    // MARK: Leaving out the background color

    @Test func movingARectangleWithoutTheBackground() {
        let setup = Setup()
        setup.settings.selectionOmitsBackground = true
        // Something for the edge to cover, if it came along.
        setup.document.perform("Blue") {
            $0.draw { $0.fill(PixelRect(x: 20, y: 0, width: 20, height: 30), with: blue); return $0.bounds }
        }
        setup.drag((4, 4), (10, 10))
        setup.drag((7, 7), (27, 7))
        let image = setup.bitmap(setup.redLayer)
        #expect(image[24, 4] == blue && image[25, 5] == red && image[30, 10] == blue)
        #expect(count(red, in: image) == 25 && count(blue, in: image) == 600 - 25)
    }

    @Test func otherColorsAreNotLeftOut() {
        let setup = Setup()
        setup.settings.selectionOmitsBackground = true
        setup.settings.background = red
        setup.drag((4, 4), (10, 10))
        setup.drag((7, 7), (27, 7), modifiers: .option)
        let image = setup.bitmap(setup.redLayer)
        #expect(count(red, in: image) == 25, "only the original")
        setup.settings.selectionOmitsBackground = false
        setup.drag((27, 7), (27, 17), modifiers: .option)
        #expect(count(red, in: setup.bitmap(setup.redLayer)) == 50, "the option applies to each move")
    }

    // MARK: Starting outside the canvas

    @Test func selectingFromOutsideTheCanvas() throws {
        let setup = Setup()
        let window = try #require(setup.controller.window), content = try #require(window.contentView)
        window.layoutIfNeeded()
        func event(_ type: NSEvent.EventType, _ x: Double, _ y: Double) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: setup.canvas.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1))
        }
        /// Presses on whatever view is really there.
        func drag(from start: (Double, Double), to end: (Double, Double)) throws {
            var events = [
                try event(.leftMouseDragged, end.0, end.1), try event(.leftMouseUp, end.0, end.1),
            ]
            setup.canvas.nextDragEvent = { _ in events.isEmpty ? nil : events.removeFirst() }
            let down = try event(.leftMouseDown, start.0, start.1)
            let view = try #require(content.hitTest(content.convert(down.locationInWindow, from: nil)))
            #expect(view !== setup.canvas, "the press is outside")
            view.mouseDown(with: down)
        }

        try drag(from: (-20.5, -15.5), to: (7.5, 9.5))
        #expect(setup.tools.selection?.area == PixelRect(x: 0, y: 0, width: 8, height: 10))
        try drag(from: (60.5, 50.5), to: (30.5, 20.5))
        #expect(setup.tools.selection?.area == PixelRect(x: 30, y: 20, width: 10, height: 10))
        try drag(from: (-20.5, 10.5), to: (60.5, 12.5))
        #expect(setup.tools.selection?.area == PixelRect(x: 0, y: 10, width: 40, height: 3))
        // Never touching the canvas selects nothing, and neither does a click.
        try drag(from: (-20.5, -15.5), to: (-5.5, 20.5))
        #expect(setup.tools.selection == nil)
        setup.tools.selectAll()
        try drag(from: (-20.5, -15.5), to: (-20.5, -15.5))
        #expect(setup.tools.selection == nil)

        // Other tools still ignore the space around the canvas.
        setup.settings.tool = .brush
        try drag(from: (-20.5, 5.5), to: (20.5, 5.5))
        #expect(setup.document.undoManager?.canUndo == false)
    }

    // MARK: Flood selection

    @Test func floodSelectingAndMoving() {
        let setup = Setup()
        setup.settings.tool = .floodSelection
        setup.drag((6, 6), (6, 6))
        #expect(setup.tools.selection?.region.parts == [square] && !setup.tools.isDragging)
        // Dragging it moves it, and a click elsewhere selects again.
        setup.drag((6, 6), (26, 16))
        var image = setup.bitmap(setup.redLayer)
        #expect(image[25, 15] == red && image[5, 5] == .clear && count(red, in: image) == 25)
        setup.drag((0, 0), (0, 0))
        let white = setup.tools.selection?.region
        #expect(white?.contains(PixelPoint(x: 39, y: 29)) == true && white?.contains(PixelPoint(x: 26, y: 16)) == false)
        #expect(white?.contains(PixelPoint(x: 6, y: 6)) == false, "the hole isn't white")
        #expect(setup.tools.deleteSelection())
        image = setup.bitmap(setup.redLayer)
        #expect(count(.white, in: image) == 0 && count(red, in: image) == 25)
    }

    @Test func theToleranceAdjustsTheLastFloodSelection() {
        let setup = Setup()
        let pink = Pixel(red: 255, green: 40, blue: 40)
        setup.document.perform("Pink") {
            $0.draw { $0.fill(PixelRect(x: 10, y: 5, width: 3, height: 5), with: pink); return $0.bounds }
        }
        setup.settings.tool = .floodSelection
        setup.drag((6, 6), (6, 6))
        setup.settings.selectionTolerance = 50
        setup.tools.refreshFloodSelection()
        #expect(setup.tools.selection?.area == PixelRect(x: 5, y: 5, width: 8, height: 5))
        setup.settings.selectionTolerance = 0
        setup.tools.refreshFloodSelection()
        #expect(setup.tools.selection?.area == square)
        // Not after it has been changed in another way.
        setup.tools.invertSelection()
        let parts = setup.tools.selection?.region.parts
        setup.settings.selectionTolerance = 50
        setup.tools.refreshFloodSelection()
        #expect(setup.tools.selection?.region.parts == parts)
    }

    @Test func switchingBetweenTheSelectionToolsKeepsTheSelection() {
        let setup = Setup()
        setup.settings.tool = .floodSelection
        setup.drag((6, 6), (6, 6))
        setup.settings.tool = .selection
        #expect(setup.tools.selection?.area == square)
        setup.settings.tool = .floodSelection
        setup.tools.selectAll()
        #expect(setup.settings.tool == .floodSelection && setup.tools.selection?.area == PixelRect(small))
        setup.settings.tool = .brush
        #expect(setup.tools.selection == nil)
        setup.settings.tool = .floodSelection
        setup.drag((6, 6), (6, 6))
        setup.drag((-5, 6), (-5, 6))
        #expect(setup.tools.selection == nil, "a click outside deselects")
    }

    @Test func floodSelectionsCopyTheirShape() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let setup = Setup()
        setup.document.perform("Ellipse") {
            $0.draw { $0.draw(
                .ellipse(from: PixelPoint(x: 15, y: 5), to: PixelPoint(x: 34, y: 24)), fill: .color(blue)) }
        }
        let blues = count(blue, in: setup.bitmap(setup.redLayer))
        setup.settings.tool = .floodSelection
        setup.drag((25, 15), (25, 15))
        #expect(setup.canvas.copySelection(to: pasteboard))
        let copied = try #require(CanvasView.pixels(on: pasteboard))
        #expect(copied.size == PixelSize(width: 20, height: 20))
        #expect(count(blue, in: copied) == blues && count(.clear, in: copied) == 400 - blues)
    }

    // MARK: Inverting

    @Test func invertingTwiceBringsItBack() {
        let setup = Setup()
        setup.tools.invertSelection()
        #expect(setup.tools.selection == nil, "nothing to invert")
        setup.drag((5, 5), (9, 9))
        setup.tools.invertSelection()
        let selection = setup.tools.selection
        #expect(selection?.area == PixelRect(small))
        #expect(selection?.region.contains(PixelPoint(x: 5, y: 5)) == false)
        #expect(selection?.region.contains(PixelPoint(x: 4, y: 5)) == true)
        #expect(selection?.region.contains(PixelPoint(x: 10, y: 9)) == true)
        setup.tools.invertSelection()
        #expect(setup.tools.selection?.region.parts == [square])

        setup.tools.selectAll()
        setup.tools.invertSelection()
        #expect(setup.tools.selection == nil, "everything was selected")
    }

    @Test func theOutlineOnlyFollowsTheEdges() throws {
        let setup = Setup()
        setup.drag((5, 5), (9, 9))
        setup.tools.invertSelection()
        let outline = try #require(setup.canvas.selectionOutline)
        var starts = 0, points: Set<[CGFloat]> = []
        outline.applyWithBlock {
            let element = $0.pointee
            if element.type == .moveToPoint { starts += 1 }
            if element.type != .closeSubpath { points.insert([element.points[0].x, element.points[0].y]) }
        }
        #expect(starts == 2, "the canvas and the hole")
        #expect(points.isSuperset(of: [[0, 0], [40, 0], [40, 30], [0, 30], [5, 5], [10, 5], [10, 10], [5, 10]]))
        #expect(!outline.contains(CGPoint(x: 7, y: 7), using: .evenOdd))
        #expect(outline.contains(CGPoint(x: 2, y: 7), using: .evenOdd))
    }

    @Test func deletingAnInvertedSelection() {
        let setup = Setup()
        setup.drag((5, 5), (9, 9))
        setup.tools.invertSelection()
        #expect(setup.tools.deleteSelection())
        let image = setup.bitmap(setup.redLayer)
        #expect(count(red, in: image) == 25 && count(.clear, in: image) == 1200 - 25)
    }

    @Test func copyingAndMovingAnInvertedSelection() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let setup = Setup()
        setup.drag((5, 5), (9, 9))
        setup.tools.invertSelection()
        for merged in [false, true] {
            #expect(merged ? setup.canvas.copyMerged(to: pasteboard) : setup.canvas.copySelection(to: pasteboard))
            let copied = try #require(CanvasView.pixels(on: pasteboard))
            #expect(copied.size == small && count(.clear, in: copied) == 25 && count(red, in: copied) == 0)
        }

        setup.drag((20, 20), (30, 20))
        let image = setup.bitmap(setup.redLayer)
        // The square stays, except where the white that moved now covers it.
        #expect(image[0, 0] == .clear && image[5, 5] == red && image[10, 0] == .white)
        #expect(count(red, in: image) == 25 && image[15, 5] == .clear, "the hole moved too")

        // The part that went off the canvas can't be selected any more.
        setup.tools.invertSelection()
        #expect(setup.tools.selection?.region.contains(PixelPoint(x: 15, y: 5)) == true)
        #expect(setup.tools.selection?.region.contains(PixelPoint(x: 0, y: 0)) == true)
        #expect(setup.tools.selection?.region.contains(PixelPoint(x: 30, y: 20)) == false)
    }

    @Test func colorsAndTransformsRespectAnInvertedSelection() {
        let setup = Setup()
        setup.drag((5, 5), (9, 9))
        setup.tools.invertSelection()
        setup.controller.invertColors(nil)
        var image = setup.bitmap(setup.redLayer)
        #expect(count(red, in: image) == 25 && count(.black, in: image) == 1200 - 25)
        setup.controller.flipLayerHorizontal(nil)
        image = setup.bitmap(setup.redLayer)
        #expect(image[5, 5] == .black && image[32, 7] == .clear && image[0, 0] == .black)
    }

    // MARK: Menu and palette

    @Test func theSelectionMenu() throws {
        _ = NSApplication.shared
        let menus = MainMenu.make().items.compactMap(\.submenu)
        let menu = try #require(menus.first { $0.title == "Selection" })
        #expect(menu.items.map(\.title) == ["Select All", "Deselect", "Invert Selection"])
        #expect(menus.first { $0.title == "Edit" }?.items.contains { $0.title.contains("elect") } == false)
        // Nothing else has its shortcut.
        let keys = menus.flatMap(\.items).filter { !$0.keyEquivalent.isEmpty }
            .filter { $0.keyEquivalent == "i" && $0.keyEquivalentModifierMask == [.command, .control] }
        #expect(keys.map(\.title) == ["Invert Selection"])

        let setup = Setup()
        #expect(!setup.canvas.validateMenuItem(menu.items[2]))
        #expect(NSApp.sendAction(try #require(menu.items[0].action), to: setup.canvas, from: nil))
        #expect(setup.tools.selection?.area == PixelRect(small))
        #expect(setup.canvas.validateMenuItem(menu.items[2]))
    }
}
