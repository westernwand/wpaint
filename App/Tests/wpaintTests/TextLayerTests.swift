// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import PaintCore
import Testing
@testable import wpaint

private let size = PixelSize(width: 300, height: 200)

private struct Setup {
    let controller: DocumentWindowController
    let document: ImageDocument
    let settings: ToolSettings
    var layers: LayersModel { controller.layers }
    var canvas: CanvasView { controller.canvas }
    var tools: ToolController { canvas.tools }
    var undo: UndoManager { document.undoManager! }
    var active: Layer { document.contents.activeLayer }
    /// The text view that is open on the canvas.
    var typing: TypingView? { canvas.subviews.compactMap { ($0 as? TextEditor)?.textView }.first }

    init(_ tool: Tool = .text, contents: PaintDocument = PaintDocument(size: size)) {
        document = makeDocument(contents)
        settings = makeSettings(tool)
        settings.textStyle.fontSize = 24
        controller = DocumentWindowController(document: document, settings: settings)
    }

    @discardableResult
    func drag(_ points: (Double, Double)..., modifiers: NSEvent.ModifierFlags = []) -> Bool {
        let points = points.map { CGPoint(x: $0.0, y: $0.1) }
        guard tools.mouseDown(at: points[0], modifiers: modifiers) else { return false }
        for point in points.dropFirst() { tools.mouseDragged(to: point, modifiers: modifiers) }
        tools.mouseUp()
        return true
    }

    func type(_ text: String) throws {
        try #require(typing).insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    /// Adds a finished text layer.
    func add(_ text: String, at point: (Double, Double) = (50, 60)) throws {
        settings.tool = .text
        drag(point)
        try type(text)
        #expect(tools.confirmPending())
    }

    func validates(_ action: Selector) -> Bool {
        controller.validateMenuItem(NSMenuItem(title: "", action: action, keyEquivalent: ""))
    }
}

private func visibleArea(_ image: Bitmap, on background: Pixel = .white) -> PixelRect {
    var area = PixelRect.empty
    for y in 0..<image.height {
        for x in 0..<image.width where image[x, y] != background {
            area = area.union(PixelRect(x: x, y: y, width: 1, height: 1))
        }
    }
    return area
}

@Suite(.serialized)
struct TextLayerTests {
    // MARK: Typing

    @Test func typingMakesATextLayer() throws {
        let setup = Setup()
        let before = setup.document.flattened
        setup.drag((50, 60))
        #expect(setup.typing != nil && setup.tools.status.isTyping)
        #expect(setup.controller.window?.firstResponder === setup.typing)
        try setup.type("Hello")
        #expect(setup.document.flattened == before, "only the text box shows it so far")
        #expect(!setup.undo.canUndo)
        #expect(setup.tools.confirmPending())

        #expect(setup.typing == nil && !setup.tools.status.isTyping)
        #expect(setup.controller.window?.firstResponder === setup.canvas)
        #expect(setup.active.text?.string == "Hello" && setup.active.name == "Hello")
        #expect(setup.active.text?.runs.first?.style.color == red)
        #expect(setup.layers.activeRow?.isText == true)
        let area = visibleArea(setup.document.flattened)
        #expect(abs(area.y + area.height / 2 - 60) < 6, "the click is in the middle of the line")
        #expect(area.x >= 50 && area.x < 55)

        #expect(setup.undo.undoActionName == "Text")
        setup.undo.undo()
        #expect(setup.document.flattened == before && setup.document.contents.layers.count == 1)
        #expect(!setup.undo.canUndo, "it's one step")
    }

    @Test func escapeAndEmptyTextLeaveNothing() throws {
        let setup = Setup()
        for text in ["Hello", "", "  \n "] {
            setup.drag((50, 60))
            try setup.type(text)
            if text == "Hello" { setup.typing?.cancelOperation(nil) } else { setup.tools.finishPending() }
            #expect(setup.typing == nil && setup.document.contents.layers.count == 1 && !setup.undo.canUndo)
        }
    }

    @Test func otherCommandsKeepWhatWasTyped() throws {
        let setup = Setup()
        setup.drag((50, 60))
        try setup.type("One")
        setup.settings.tool = .brush
        #expect(setup.active.text?.string == "One")

        setup.settings.tool = .text
        setup.drag((50, 120))
        try setup.type("Two")
        setup.drag((250, 20))
        #expect(setup.typing == nil && setup.active.text?.string == "Two", "a click outside finishes it")

        setup.drag((50, 170))
        try setup.type("Three")
        setup.document.willPerformCommand?()  // Saving calls this.
        #expect(setup.active.text?.string == "Three" && setup.document.contents.layers.count == 4)

        setup.drag((200, 170))
        try setup.type("Four")
        setup.layers.activate(setup.document.contents.layers[0].id)
        #expect(setup.typing == nil && setup.document.contents.layers.last?.text?.string == "Four")
    }

    @Test func draggingABoxWrapsText() throws {
        let setup = Setup()
        setup.drag((150, 100), (90, 30), (40, 20))
        #expect(setup.tools.textBox == nil)
        try setup.type("several words that wrap")
        setup.tools.finishPending()
        #expect(setup.active.text?.boxWidth == 110)
        #expect(setup.active.textPosition == PixelPoint(x: 40, y: 20))
        let area = visibleArea(setup.document.flattened)
        #expect(area.height > 50 && area.width <= 112)
    }

    @Test func commandReturnFinishesAndReturnDoesNot() throws {
        let setup = Setup()
        setup.drag((50, 60))
        try setup.type("Hello")
        func press(_ modifiers: NSEvent.ModifierFlags) throws -> Bool {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            return try #require(setup.typing).performKeyEquivalent(with: event)
        }
        #expect(try !press([]) && setup.typing != nil)
        #expect(try press(.command) && setup.typing == nil)
        #expect(setup.active.text?.string == "Hello")
    }

    @Test func undoWhileTypingOnlyChangesTheText() throws {
        let setup = Setup()
        try setup.add("First")
        setup.drag((50, 150))
        let typing = try #require(setup.typing)
        let item = NSMenuItem(title: "", action: #selector(CanvasView.undo), keyEquivalent: "")
        #expect(!typing.validateMenuItem(item), "nothing was typed yet")
        try setup.type("Second")
        #expect(typing.validateMenuItem(item))
        typing.undo(nil)
        #expect(typing.string == "" && setup.document.contents.layers.count == 3)
        typing.redo(nil)
        #expect(typing.string == "Second")
        setup.tools.finishPending()
        #expect(setup.undo.undoActionName == "Text")
    }

    // MARK: Editing

    @Test func clickingTextEditsIt() throws {
        let setup = Setup()
        try setup.add("Hello")
        let before = setup.document.contents, image = setup.document.flattened
        setup.layers.activate(setup.document.contents.layers[0].id)
        setup.drag((60, 60))
        #expect(setup.typing?.string == "Hello" && setup.active.id == before.layers[1].id)
        #expect(visibleArea(setup.document.flattened).isEmpty, "the text isn't shown twice")
        try setup.type("X")
        #expect(setup.typing?.string != "XHello" && setup.typing?.string != "HelloX", "it goes where the click was")
        setup.tools.finishPending()
        #expect(setup.active.text?.string.count == 6)
        #expect(setup.active.textPosition == before.layers[1].textPosition)
        #expect(setup.layers.activeRow?.name == setup.active.text?.string, "the name follows")
        #expect(setup.undo.undoActionName == "Edit Text")
        setup.undo.undo()
        #expect(setup.document.contents.layers == before.layers && setup.document.flattened == image)
    }

    @Test func leavingTextAsItWasIsNotAStep() throws {
        let setup = Setup()
        try setup.add("Hello")
        let before = setup.document.contents
        setup.drag((60, 60))
        setup.tools.finishPending()
        #expect(setup.document.contents == before && setup.undo.undoActionName == "Text")
        setup.drag((60, 60))
        try setup.type("X")
        setup.tools.cancelPending()
        #expect(setup.document.contents == before && setup.undo.undoActionName == "Text")
    }

    @Test func removingAllTextRemovesItsLayer() throws {
        let setup = Setup()
        try setup.add("Hello")
        setup.drag((60, 60))
        setup.typing?.selectAll(nil)
        try setup.type("")
        setup.typing?.delete(nil)
        setup.tools.finishPending()
        #expect(setup.document.contents.layers.count == 1)
        setup.undo.undo()
        #expect(setup.document.contents.layers.count == 2 && setup.active.text?.string == "Hello")
    }

    @Test func chosenNamesStay() throws {
        let setup = Setup()
        try setup.add("Hello")
        setup.layers.rename(setup.active.id, to: "Title")
        setup.drag((60, 60))
        try setup.type("X")
        setup.tools.finishPending()
        #expect(setup.active.name == "Title")
        #expect(TextContent("\n  \n A line \nmore").layerName == "A line")
        #expect(TextContent(String(repeating: "a", count: 50)).layerName.count == 31)
    }

    @Test func lockedAndHiddenTextIsLeftAlone() throws {
        let setup = Setup()
        try setup.add("Hello")
        setup.layers.toggleLock(of: setup.active.id)
        #expect(!setup.drag((60, 60)) && setup.typing == nil, "it beeps")
        setup.layers.toggleLock(of: setup.active.id)
        setup.layers.toggleVisibility(of: setup.active.id)
        setup.drag((60, 60))
        #expect(setup.typing?.string == "", "this is new text")
    }

    /// Finishing text mustn't make it jump.
    @Test(arguments: ["Helvetica", "Times-Roman", "Menlo-Regular", "Zapfino"])
    func textStaysInPlaceWhenFinished(font: String) throws {
        let setup = Setup()
        setup.settings.textStyle = .init(fontName: font, fontSize: 16)
        setup.drag((60, 30))
        try setup.type("line 1\n\nline 2\n\nline 3")
        let editor = try #require(setup.tools.textEditor)
        editor.textView.insertionPointColor = .clear
        let picture = try #require(editor.textView.bitmapImageRepForCachingDisplay(in: editor.textView.bounds))
        editor.textView.cacheDisplay(in: editor.textView.bounds, to: picture)
        let shown = try ImageFile.decode(try #require(picture.tiffRepresentation))
        let scale = Double(shown.width) / editor.textView.bounds.width
        let ink = try #require(shown.visibleBounds)
        let origin = editor.textView.convert(CGPoint.zero, to: setup.canvas)
        setup.tools.finishPending()
        let drawn = setup.active.canvasBounds
        // Tall letters can reach outside the text view, which cuts them off in this picture.
        if font != "Zapfino" {
            #expect(abs(Double(ink.y) / scale + origin.y - Double(drawn.y)) <= 1)
            #expect(abs(Double(ink.maxY) / scale + origin.y - Double(drawn.maxY)) <= 1)
        }
        #expect(abs(Double(ink.x) / scale + origin.x - Double(drawn.x)) <= 2)
        #expect(abs(Double(ink.maxX) / scale + origin.x - Double(drawn.maxX)) <= 2)
    }

    /// Every line has to be where the finished text has it, not only the first.
    @Test(arguments: [("Helvetica", 16.0), ("Helvetica", 24), ("Times-Roman", 21.5), ("Menlo-Regular", 13), ("ArialMT", 40), ("Zapfino", 20)])
    func everyLineStaysInPlace(font: String, fontSize: Double) throws {
        let setup = Setup()
        setup.settings.textStyle = .init(fontName: font, fontSize: fontSize)
        setup.drag((60, 20))
        func check(_ comment: Comment) throws {
            let editor = try #require(setup.tools.textEditor)
            let layout = try #require(editor.textView.layoutManager)
            var found: [CGFloat] = [], i = 0
            while i < layout.numberOfGlyphs {
                var range = NSRange()
                let rect = layout.lineFragmentRect(forGlyphAt: i, effectiveRange: &range)
                // Line breaks have no letters, so they can't show where theirs stand.
                let isEmpty = editor.textView.string.utf16.dropFirst(i).first == 10
                found.append(isEmpty ? .nan : rect.minY + layout.location(forGlyphAt: i).y)
                i = NSMaxRange(range)
            }
            let expected = editor.content.measured.lines.map(\.baseline)
            #expect(found.count == expected.count, comment)
            for (a, b) in zip(found, expected) where !a.isNaN { #expect(abs(a - b) < 0.01, comment) }
        }
        try setup.type("line 1\n\nline 2\n\nline 3")
        try check("empty lines")
        try setup.type(" 日本 🎨\nmore")
        try check("other fonts")
        setup.tools.changeText("Line Spacing") { $0.lineSpacing = 1.7 }
        try check("line spacing")
        setup.tools.changeText("Box Width") { $0.boxWidth = 150 }
        try setup.type(" and several words that wrap")
        try check("wrapping")
        setup.typing?.setSelectedRange(NSRange(location: 2, length: 3))
        setup.tools.changeTextStyle("Font Size") { $0.fontSize = 50 }
        try check("a larger piece")
    }

    /// The cursor's line mustn't move when its first letter is typed.
    @Test func anEmptyLastLineIsAsHighAsAFullOne() throws {
        let setup = Setup()
        setup.drag((60, 20))
        try setup.type("one\n")
        let layout = try #require(setup.typing?.layoutManager)
        layout.ensureLayout(for: try #require(setup.typing?.textContainer))
        let empty = layout.extraLineFragmentRect
        try setup.type("x")
        let full = layout.lineFragmentRect(forGlyphAt: 4, effectiveRange: nil)
        #expect(empty.minY == full.minY && empty.height == full.height)
    }

    @Test func stylesSurviveEditing() throws {
        let setup = Setup()
        setup.drag((20, 60))
        try setup.type("Plain 日本 text")
        let typing = try #require(setup.typing)
        typing.setSelectedRange(NSRange(location: 0, length: 5))
        typing.underline(nil)
        typing.loosenKerning(nil)
        typing.superscript(nil)
        typing.turnOffLigatures(nil)
        setup.tools.finishPending()
        let text = try #require(setup.active.text)
        let style = text.runs[0].style
        // AppKit leaves out the space after the last letter.
        #expect(text.runs.map(\.text) == ["Plai", "n", " ", "日本", " text"])
        #expect(text.missingFonts == [], "the font that AppKit chose for the kanji can be found")
        #expect(style.isUnderlined && style.kerning != nil && style.baselineOffset > 5 && style.ligatures == 0)
        #expect(text.runs[2].style == TextContent.Style(fontSize: 24, color: red))

        setup.drag((30, 60))
        #expect(setup.tools.textEditor?.content == text, "opening it changes nothing")
        setup.typing?.selectAll(nil)
        setup.typing?.unscript(nil)
        setup.typing?.setTextColor(.blue, range: NSRange(location: 0, length: 2))
        setup.typing?.setFont(NSFont(name: "Menlo-Regular", size: 12)!, range: NSRange(location: 9, length: 4))
        setup.tools.finishPending()
        let changed = try #require(setup.active.text)
        #expect(changed.runs.map(\.text) == ["Pl", "ai", "n", " ", "日本", " ", "text"])
        #expect(changed.runs[0].style.color == Pixel(red: 0, green: 0, blue: 255))
        #expect(changed.runs[6].style.fontName == "Menlo-Regular")
        #expect(changed.runs.allSatisfy { $0.style.baselineOffset == 0 })
    }

    @Test func pastedTextLosesWhatLayersCannotKeep() throws {
        let setup = Setup()
        setup.drag((20, 60))
        let typing = try #require(setup.typing)
        let paragraph = NSMutableParagraphStyle()
        paragraph.firstLineHeadIndent = 40
        typing.insertText(NSAttributedString(string: "Link", attributes: [
            .font: NSFont.systemFont(ofSize: 20), .link: URL(string: "https://example.com")!,
            .backgroundColor: NSColor.yellow, .paragraphStyle: paragraph,
        ]), replacementRange: NSRange(location: 0, length: 0))
        let attributes = try #require(typing.textStorage).attributes(at: 0, effectiveRange: nil)
        #expect(attributes[.link] == nil && attributes[.backgroundColor] == nil)
        #expect((attributes[.paragraphStyle] as? NSParagraphStyle)?.firstLineHeadIndent == 0)
        #expect((attributes[.font] as? NSFont)?.familyName == "Helvetica Neue")
        setup.tools.finishPending()
        #expect(setup.active.text?.missingFonts == [])
    }

    @Test func theFormatMenuWorksOnTheTextBox() throws {
        let format = try #require(MainMenu.make().items.compactMap(\.submenu).first { $0.title == "Format" })
        let items = format.items.flatMap { $0.submenu?.items ?? [$0] }.filter { !$0.isSeparatorItem }
        #expect(items.count == 24)
        let textView = TypingView()
        for item in items {
            let action = try #require(item.action)
            #expect(item.target?.responds(to: action)
                ?? (textView.responds(to: action) || NSApplication.shared.responds(to: action)), "\(item.title)")
        }
    }

    // MARK: Transforming

    @Test func transformedTextStaysEditable() throws {
        let setup = Setup()
        try setup.add("Hello")
        let start = setup.active
        #expect(setup.tools.beginTransform() && setup.tools.transformCorners != nil)
        setup.drag((60, 60), (90, 80))
        setup.tools.finishPending()
        #expect(setup.active.textPosition == start.textPosition.map { PixelPoint(x: $0.x + 30, y: $0.y + 20) })
        #expect(setup.active.bitmap == start.bitmap)

        let small = setup.active.canvasBounds
        setup.tools.beginTransform()
        // Just outside, as a click inside such a small box moves it.
        let corner = (x: Double(small.maxX + 1), y: Double(small.maxY + 1))
        setup.drag((corner.x, corner.y), (corner.x + Double(small.width), corner.y + Double(small.height)))
        let preview = visibleArea(setup.document.flattened)
        #expect(setup.undo.undoActionName == "Free Transform")
        setup.tools.finishPending()
        let large = setup.active.canvasBounds
        #expect(abs(large.width - 2 * small.width) < 6 && setup.active.text?.string == "Hello")
        #expect(abs(large.x - preview.x) < 6 && abs(large.maxY - preview.maxY) < 6, "it ends up where it was shown")
        let point = setup.active.canvasBounds
        setup.drag((Double(point.x + point.width / 2), Double(point.y + point.height / 2)))
        #expect(setup.typing?.string == "Hello")
        #expect(setup.tools.textEditor.map { $0.frame.width > Double(large.width) } == true, "shown at its size")
        setup.tools.cancelPending()

        for _ in 0..<3 { setup.undo.undo() }
        #expect(setup.document.contents.layers.count == 1)
    }

    @Test func cancellingATransformRestoresText() throws {
        let setup = Setup()
        try setup.add("Hello")
        let before = setup.document.contents, image = setup.document.flattened
        setup.tools.beginTransform()
        setup.tools.turnTransform()
        #expect(setup.tools.status.isTransformingText)
        #expect(setup.document.flattened != image)
        setup.tools.cancelPending()
        #expect(setup.document.contents == before && setup.document.flattened == image)
    }

    @Test func turningAndFlippingTheLayerKeepsText() throws {
        let setup = Setup()
        try setup.add("Hello")
        let before = setup.active.canvasBounds
        setup.controller.rotateLayer(nil)
        #expect(setup.undo.undoActionName == "Rotate Layer" && setup.active.text?.string == "Hello")
        #expect(abs(setup.active.canvasBounds.width - before.height) <= 2)
        setup.controller.flipLayerHorizontal(nil)
        #expect(setup.active.text?.string == "Hello")
        // It opens upright, in the same place.
        let area = setup.active.canvasBounds
        setup.drag((Double(area.x + area.width / 2), Double(area.y + area.height / 2)))
        let editor = try #require(setup.tools.textEditor)
        #expect(editor.frame.width > editor.frame.height)
        #expect(abs(editor.frame.midX - Double(area.x + area.width / 2)) < 8)
    }

    // MARK: Drawing and selecting

    @Test func drawingOnTextBeeps() throws {
        let setup = Setup()
        try setup.add("Hello")
        let before = setup.document.contents
        for tool in Tool.allCases where !tool.selects && ![.text, .zoom, .eyedropper].contains(tool) {
            setup.settings.tool = tool
            #expect(!setup.drag((60, 60), (70, 70)), "\(tool.name)")
        }
        setup.canvas.clearImage(nil)
        setup.controller.invertColors(nil)
        setup.tools.selectAll()
        #expect(!setup.tools.deleteSelection())
        #expect(setup.document.contents == before && setup.undo.undoActionName == "Text")
        #expect(!setup.validates(#selector(DocumentWindowController.invertColors)))
        #expect(!setup.validates(#selector(DocumentWindowController.toggleTransparencyLock)))
    }

    @Test func selectionsOnTextCoverTheCanvas() throws {
        let setup = Setup(.selection)
        try setup.add("Hello")
        setup.settings.tool = .selection
        setup.drag((10, 20), (250, 150))
        #expect(setup.canvas.selectedCanvasArea == PixelRect(x: 10, y: 20, width: 241, height: 131))
        #expect(!setup.drag((60, 60), (80, 80)), "text can't be moved out of its layer")
        let copied = try #require(setup.tools.selectedPixels)
        #expect(copied.visibleBounds?.width == setup.active.canvasBounds.width)
        // It stays where it is on other layers.
        setup.layers.activate(setup.document.contents.layers[0].id)
        #expect(setup.canvas.selectedCanvasArea == PixelRect(x: 10, y: 20, width: 241, height: 131))
        setup.layers.activate(setup.document.contents.layers[1].id)
        #expect(setup.canvas.selectedCanvasArea == PixelRect(x: 10, y: 20, width: 241, height: 131))
        setup.tools.selectAll()
        #expect(setup.canvas.selectedCanvasArea == setup.document.contents.bounds)
        setup.controller.cropToSelection(nil)
        #expect(setup.active.text?.string == "Hello")
    }

    @Test func pastingOntoTextMakesALayer() throws {
        let setup = Setup()
        try setup.add("Hello")
        let before = setup.document.contents
        #expect(setup.tools.paste(Bitmap(width: 10, height: 10, fill: red), at: CGPoint(x: 100, y: 100)))
        setup.tools.cancelPending()
        #expect(setup.document.contents.layers == before.layers)
        setup.tools.paste(Bitmap(width: 10, height: 10, fill: red), at: CGPoint(x: 100, y: 100))
        setup.tools.finishPending()
        #expect(setup.document.contents.layers.count == 3 && setup.active.text == nil)
        #expect(setup.document.flattened[105, 105] == red)
        #expect(setup.undo.undoActionName == "Paste")
    }

    @Test func rasterizedTextCanBePainted() throws {
        let setup = Setup()
        #expect(!setup.validates(#selector(DocumentWindowController.rasterizeLayer)))
        try setup.add("Hello")
        #expect(setup.validates(#selector(DocumentWindowController.rasterizeLayer)))
        let image = setup.document.flattened
        setup.controller.rasterizeLayer(nil)
        #expect(setup.document.flattened == image && setup.layers.activeRow?.isText == false)
        #expect(setup.undo.undoActionName == "Rasterize Layer")
        setup.settings.tool = .brush
        #expect(setup.drag((5, 5), (290, 190)))
        #expect(setup.document.flattened[5, 5] == red)
        setup.undo.undo()
        setup.undo.undo()
        #expect(setup.active.text?.string == "Hello")
    }

    // MARK: Files and fonts

    @Test func savingKeepsTextEditable() throws {
        let setup = Setup()
        setup.drag((50, 60))
        try setup.type("Hello")
        setup.document.willPerformCommand?()
        let saved = try setup.document.fileWrapper(ofType: "")
        let other = ImageDocument()
        try other.read(from: saved, ofType: "")
        #expect(other.contents.layers == setup.document.contents.layers)
    }

    @Test func missingFontsAreOnlyReplacedAfterAsking() throws {
        let text = TextContent("Hello", .init(fontName: "NoSuchFont-Bold", fontSize: 24))
        let contents = PaintDocument(size: size, layers: [
            Layer(name: "Background", content: .raster(Bitmap(size: size, fill: .white))),
            Layer(name: "Hello", text: text, at: PixelPoint(x: 50, y: 50)),
        ])!
        let setup = Setup(contents: contents)
        var asked: [[String]] = [], answer = false
        setup.tools.askAboutFonts = { asked.append($0); $1(answer) }

        setup.drag((60, 65))
        setup.controller.freeTransform(nil)
        setup.controller.rotateImageLeft(nil)
        setup.controller.flipLayerHorizontal(nil)
        #expect(asked == Array(repeating: ["NoSuchFont-Bold"], count: 4))
        #expect(setup.typing == nil && !setup.tools.hasPendingWork && setup.document.contents == contents)

        answer = true
        setup.drag((60, 65))
        #expect(setup.typing?.string == "Hello")
        setup.tools.finishPending()
        #expect(setup.document.contents.layers == contents.layers, "looking at it replaces nothing")
        setup.drag((60, 65))
        try setup.type("!")
        setup.tools.finishPending()
        #expect(setup.active.text?.missingFonts == [])
        setup.controller.rotateImageLeft(nil)
        #expect(asked.count == 6, "there is nothing left to ask")
    }
}
