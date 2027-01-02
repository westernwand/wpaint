// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import PaintCore
import SwiftUI
import Testing
@testable import wpaint

private let size = PixelSize(width: 300, height: 200)
private let blue = Pixel(red: 0, green: 0, blue: 255)

private struct Setup {
    let controller: DocumentWindowController
    let document: ImageDocument
    let settings: ToolSettings
    var canvas: CanvasView { controller.canvas }
    var tools: ToolController { canvas.tools }
    var active: Layer { document.contents.activeLayer }
    var text: TextContent? { active.text }
    var shown: TextInspector.Contents? { tools.status.text }

    /// Starts with a finished text layer.
    init(_ text: TextContent? = TextContent("Hello there", .init(fontSize: 24, color: red)), tool: Tool = .text) {
        var contents = PaintDocument(size: size)
        if let text { contents.add(Layer(name: "Hello there", text: text, at: PixelPoint(x: 50, y: 50))) }
        document = makeDocument(contents)
        settings = makeSettings(tool)
        controller = DocumentWindowController(document: document, settings: settings)
    }

    func click(_ x: Double, _ y: Double) {
        #expect(tools.mouseDown(at: CGPoint(x: x, y: y)))
        tools.mouseUp()
    }

    func undo() { canvas.undo(nil) }
}

@Suite(.serialized)
struct TextInspectorTests {
    @Test func itShowsTheActiveText() {
        let setup = Setup(tool: .brush)
        #expect(setup.shown?.style.fontSize == 24 && setup.shown?.isLocked == false)
        let id = setup.active.id
        setup.controller.layers.toggleLock(of: id)
        #expect(setup.shown?.isLocked == true)
        setup.tools.changeText("Alignment") { $0.alignment = .center }
        #expect(setup.text?.alignment == .natural, "a locked layer stays as it is")
        setup.controller.layers.activate(setup.document.contents.layers[0].id)
        #expect(setup.shown == nil)
        setup.controller.layers.activate(id)
        setup.controller.layers.toggleLock(of: id)
        setup.controller.rasterizeLayer(nil)
        #expect(setup.shown == nil)
        #expect(Setup(nil).shown == nil)
    }

    @Test func changesApplyAtOnceAndJoinIntoSteps() {
        let setup = Setup()
        let before = setup.document.contents, image = setup.document.flattened
        for width in 1...5 { setup.tools.changeText("Outline") { $0.outline = .init(color: blue, width: Double(width)) } }
        #expect(setup.text?.outline?.width == 5 && setup.document.flattened != image)
        setup.tools.changeText("Shadow") { $0.shadow = .init(color: blue, x: 3, y: 3, blur: 2) }
        #expect(setup.shown?.text.shadow != nil && setup.shown?.text.outline?.width == 5)

        let item = NSMenuItem(title: "", action: #selector(CanvasView.undo), keyEquivalent: "")
        #expect(setup.canvas.validateMenuItem(item) && item.title == "Undo Shadow")
        setup.undo()
        #expect(setup.text?.shadow == nil && setup.text?.outline?.width == 5)
        setup.undo()
        #expect(setup.document.contents == before && setup.document.flattened == image)
        #expect(setup.shown?.text.outline == nil)
        #expect(!setup.canvas.validateMenuItem(item))
    }

    @Test func aPauseStartsAnotherStep() {
        let setup = Setup()
        setup.tools.changeText("Outline") { $0.outline = .init(color: blue, width: 1) }
        #expect(setup.tools.adjustmentName == "Outline")
        RunLoop.main.run(until: .now + 1)
        #expect(setup.tools.adjustmentName == nil && setup.document.undoManager?.undoActionName == "Outline")
        setup.tools.changeText("Outline") { $0.outline?.width = 4 }
        setup.undo()
        #expect(setup.text?.outline?.width == 1)
    }

    @Test func otherActionsKeepTheChange() throws {
        let setup = Setup()
        setup.tools.changeTextStyle("Font Size") { $0.fontSize = 40 }
        setup.document.willPerformCommand?()  // Saving calls this.
        let other = ImageDocument()
        try other.read(from: setup.document.fileWrapper(ofType: ""), ofType: "")
        #expect(other.contents.activeLayer.text?.runs[0].style.fontSize == 40)

        setup.tools.changeTextStyle("Font Size") { $0.fontSize = 30 }
        #expect(!setup.tools.cancelPending() && setup.text?.runs[0].style.fontSize == 30, "Escape doesn't undo it")
        setup.tools.changeTextStyle("Font Size") { $0.fontSize = 20 }
        setup.click(60, 60)
        #expect(setup.tools.textEditor?.content.runs[0].style.fontSize == 20)
        setup.tools.cancelPending()
        #expect(setup.text?.runs[0].style.fontSize == 20 && setup.text?.string == "Hello there")
        #expect(setup.settings.textStyle.fontSize == 20, "the next text starts with it")
    }

    // MARK: While typing

    @Test func changesWhileTypingGoToTheSelection() throws {
        let setup = Setup()
        setup.click(60, 60)
        let typing = try #require(setup.tools.textEditor?.textView)
        typing.setSelectedRange(NSRange(location: 6, length: 5))
        setup.tools.changeTextStyle("Text Color") { $0.color = blue }
        #expect(setup.shown?.style.color == blue)
        typing.setSelectedRange(NSRange(location: 0, length: 2))
        #expect(setup.shown?.style.color == red, "it follows the selection")
        typing.setSelectedRange(NSRange(location: 3, length: 0))
        setup.tools.changeTextStyle("Font Size") { $0.fontSize = 30 }
        typing.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        setup.tools.finishPending()
        let runs = try #require(setup.text?.runs)
        #expect(runs.map(\.text) == ["Hel!lo ", "there"])
        #expect(runs.map(\.style.color) == [red, blue] && runs.allSatisfy { $0.style.fontSize == 30 })
        setup.undo()
        #expect(setup.text?.runs.count == 1, "all of it is one step")
    }

    @Test func paragraphChangesWhileTypingCanBeUndone() throws {
        let setup = Setup()
        setup.click(60, 60)
        let editor = try #require(setup.tools.textEditor)
        editor.textView.undoManager?.groupsByEvent = false
        func change(_ name: String, _ body: (inout TextContent) -> Void) {
            editor.textView.undoManager?.beginUndoGrouping()
            setup.tools.changeText(name, body)
            editor.textView.undoManager?.endUndoGrouping()
        }
        let width = editor.frame.width
        change("Alignment") { $0.alignment = .center }
        change("Box Width") { $0.boxWidth = 60 }
        #expect(editor.frame.width < width && setup.shown?.text.boxWidth == 60)
        editor.textView.undo(nil)
        #expect(editor.frame.width == width && setup.shown?.text.boxWidth == nil)
        #expect(setup.shown?.text.alignment == .center)
        editor.textView.redo(nil)
        setup.tools.finishPending()
        #expect(setup.text?.boxWidth == 60 && setup.text?.alignment == .center)
    }

    @Test func aNewTextCanBeStyledBeforeTyping() throws {
        let setup = Setup(nil)
        setup.click(40, 100)
        #expect(setup.shown != nil)
        setup.tools.changeTextStyle("Font Size") { $0.fontSize = 50 }
        setup.tools.changeTextStyle("Text Color") { $0.color = blue }
        setup.tools.changeText("Shadow") { $0.shadow = .init(color: red, x: 1, y: 1, blur: 0) }
        let typing = try #require(setup.tools.textEditor?.textView)
        typing.insertText("Big", replacementRange: NSRange(location: NSNotFound, length: 0))
        setup.tools.finishPending()
        #expect(setup.text?.runs == [.init("Big", .init(fontSize: 50, color: blue))])
        #expect(setup.text?.shadow != nil)
    }

    @Test func wrappingStartsAtTheTextsOwnWidth() {
        let setup = Setup()
        let width = setup.tools.textWidth
        let before = setup.active.canvasBounds
        #expect(abs(width - Double(before.width)) < 6)
        setup.tools.changeText("Wrap Lines") { $0.boxWidth = width }
        #expect(setup.active.canvasBounds == before, "nothing moves")
    }

    // MARK: Fonts

    @Test func changingTheFamilyKeepsTheStyle() {
        var style = TextContent.Style(fontName: "Helvetica-Bold")
        #expect(FontChoice(style).family == "Helvetica" && FontChoice(style).faces.contains { $0.title == "Bold" })
        style.setFamily("Times New Roman")
        #expect(style.fontName == "TimesNewRomanPS-BoldMT")
        style.setFamily("Zapfino")
        #expect(FontChoice(style).family == "Zapfino")
        style.setFamily("No Such Family")
        #expect(FontChoice(style).family == "Zapfino")
        for family in FontChoice.families {
            style.setFamily(family)
            #expect(TextContent("a", style).missingFonts == [], "\(family)")
        }
    }

    private func picker(_ setup: Setup, _ defaults: UserDefaults) -> FontPicker {
        let picker = FontPicker(current: "Helvetica", tools: setup.tools, defaults: defaults)
        picker.loadViewIfNeeded()
        return picker
    }

    private func press(_ command: Selector, in picker: FontPicker) {
        #expect(picker.control(picker.searchField, textView: NSTextView(), doCommandBy: command))
    }

    private func search(_ text: String, in picker: FontPicker) {
        picker.searchField.stringValue = text
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    }

    @Test func searchingFindsFonts() {
        withDefaults { defaults in
            let picker = picker(Setup(), defaults)
            #expect(picker.rows == FontChoice.families.map { .font($0) })
            #expect(picker.rows[picker.table.selectedRow] == .font("Helvetica"))
            search("new times", in: picker)
            #expect(picker.rows.contains(.font("Times New Roman")) && picker.table.selectedRow == 0)
            search("MENLO", in: picker)
            #expect(picker.rows.first == .font("Menlo"))
            search("no such font", in: picker)
            #expect(picker.rows.isEmpty && picker.table.selectedRow == -1)
        }
        for family in FontChoice.families { _ = FontChoice.sample(of: family) }
        #expect(FontChoice.sample(of: "Menlo").familyName == "Menlo")
        #expect(FontChoice.sample(of: "Webdings").familyName != "Webdings", "its name would be unreadable")
    }

    @Test(arguments: [false, true])
    func tryingFontsIsOneStep(whileTyping: Bool) throws {
        try withDefaults { defaults in
            let setup = Setup()
            if whileTyping { setup.click(60, 60) }
            let before = setup.document.contents, style = setup.settings.textStyle
            @MainActor func family() -> String? { setup.shown.map { FontChoice($0.style).family } }

            // Escape puts everything back, however long it took.
            var picker = picker(setup, defaults)
            for _ in 1...3 { press(#selector(NSResponder.moveDown), in: picker) }
            let third = try #require(picker.rows[picker.table.selectedRow].family)
            #expect(family() == third && third != "Helvetica")
            RunLoop.main.run(until: .now + 1)
            press(#selector(NSResponder.moveUp), in: picker)
            #expect(family() != third)
            press(#selector(NSResponder.cancelOperation), in: picker)
            #expect(family() == "Helvetica" && setup.settings.textStyle == style)
            #expect(setup.document.contents == before && setup.document.undoManager?.canUndo != true)
            #expect(RecentFonts.load(from: defaults) == [])

            // Searching goes back to the text's own font, and Return keeps the first result.
            picker = self.picker(setup, defaults)
            press(#selector(NSResponder.moveDown), in: picker)
            search("Menlo", in: picker)
            #expect(family() == "Helvetica")
            press(#selector(NSResponder.insertNewline), in: picker)
            #expect(family() == "Menlo" && RecentFonts.load(from: defaults) == ["Menlo"])
            picker.finish(keeps: false)
            #expect(family() == "Menlo", "it was finished already")
            #expect(self.picker(setup, defaults).rows.prefix(3) == [.title("Recent"), .font("Menlo"), .title("All Fonts")])
            setup.tools.finishPending()
            #expect(setup.text?.runs[0].style.fontName.hasPrefix("Menlo") == true)
            setup.undo()
            #expect(setup.text?.runs[0].style.fontName == "Helvetica" && setup.document.undoManager?.canUndo != true)
        }
    }

    @Test func tryingFontsOnlyAffectsTheSelectedLetters() throws {
        try withDefaults { defaults in
            let setup = Setup()
            setup.click(60, 60)
            let typing = try #require(setup.tools.textEditor?.textView)
            typing.setSelectedRange(NSRange(location: 6, length: 5))
            let picker = picker(setup, defaults)
            search("Menlo", in: picker)
            press(#selector(NSResponder.insertNewline), in: picker)
            #expect(typing.selectedRange() == NSRange(location: 6, length: 5))
            setup.tools.finishPending()
            #expect(setup.text?.runs.map(\.text) == ["Hello ", "there"])
            #expect(setup.text?.runs.map { FontChoice($0.style).family } == ["Helvetica", "Menlo"])
        }
    }

    /// Opens the real list from the button, in a window that can't be seen.
    @Test func theFontButtonOpensTheList() throws {
        let setup = Setup()
        let window = try #require(setup.controller.window)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: .now + 0.3)
        func buttons(_ view: NSView) -> [NSButton] {
            ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons)
        }
        let button = try #require(buttons(window.contentView!).first { $0.target is FontButton.Coordinator })
        let coordinator = try #require(button.target as? FontButton.Coordinator)
        #expect(button.title == "Helvetica")
        // A simulated click would stop the run loop that the tests themselves run in.
        #expect(button.isEnabled && button.action == #selector(FontButton.Coordinator.open))
        coordinator.open(button)
        let popover = try #require(coordinator.popover)
        popover.contentViewController?.view.window?.alphaValue = 0
        let picker = try #require(popover.contentViewController as? FontPicker)
        RunLoop.main.run(until: .now + 0.5)
        #expect(popover.isShown && picker.searchField.currentEditor() != nil)
        let visible = picker.table.rows(in: picker.table.visibleRect)
        #expect(visible.contains(picker.table.selectedRow), "the current font is in view")
        press(#selector(NSResponder.moveDown), in: picker)
        RunLoop.main.run(until: .now + 0.2)
        #expect(popover.isShown && button.title != "Helvetica", "it stays open while trying fonts")
        press(#selector(NSResponder.cancelOperation), in: picker)
        RunLoop.main.run(until: .now + 0.5)
        #expect(coordinator.popover == nil && button.title == "Helvetica")
    }

    @Test func savingKeepsAFontThatIsBeingTried() throws {
        try withDefaults { defaults in
            let setup = Setup()
            let picker = picker(setup, defaults)
            press(#selector(NSResponder.moveDown), in: picker)
            let font = setup.shown?.style.fontName
            setup.document.willPerformCommand?()
            press(#selector(NSResponder.cancelOperation), in: picker)
            #expect(setup.text?.runs[0].style.fontName == font)
            setup.undo()
            #expect(setup.text?.runs[0].style.fontName == "Helvetica")
        }
    }

    // MARK: Bar

    @Test func theImageOnlyMovesWhenTheToolChanges() throws {
        let setup = Setup()
        let window = try #require(setup.controller.window), width = window.frame.width
        func height() -> CGFloat {
            RunLoop.main.run(until: .now + 0.1)
            window.layoutIfNeeded()
            return setup.controller.scrollView.frame.height
        }
        let withText = height()
        setup.tools.changeText("Shadow") { $0.shadow = .init(color: blue, x: 1, y: 1, blur: 0) }
        setup.tools.changeText("Outline") { $0.outline = .init(color: blue, width: 1) }
        #expect(height() == withText)
        setup.click(60, 60)
        #expect(height() == withText, "while typing")
        setup.tools.finishPending()
        setup.controller.layers.activate(setup.document.contents.layers[0].id)
        #expect(height() == withText, "without text")
        setup.settings.tool = .brush
        #expect(height() == withText + OptionsBar.secondHeight + 4)
        #expect(window.frame.width == width)
    }

    @Test func missingFontsAreAskedAboutOnce() {
        let setup = Setup(TextContent("Hello", .init(fontName: "NoSuchFont-Bold", fontSize: 24)))
        let before = setup.document.contents
        var asked = 0, answer = false
        setup.tools.askAboutFonts = { asked += 1; $1(answer) }
        #expect(setup.shown.map { FontChoice($0.style).family } == "NoSuchFont-Bold")
        setup.tools.changeText("Outline") { $0.outline = .init(color: blue, width: 1) }
        #expect(asked == 1 && setup.document.contents == before)
        answer = true
        for width in 1...3 { setup.tools.changeText("Outline") { $0.outline = .init(color: blue, width: Double(width)) } }
        #expect(asked == 2 && setup.text?.outline?.width == 3 && setup.text?.missingFonts == [])
        setup.undo()
        #expect(setup.document.contents == before)
        setup.tools.changeTextStyle("Font") { $0.setFamily("Helvetica") }
        #expect(asked == 2 && setup.text?.missingFonts == [], "choosing a font is an answer already")
    }

    // MARK: Colours

    /// A colour for the shadow mustn't end up on the text as well.
    @Test func colorButtonsCanBeToldApartFromTheColorsWindow() throws {
        let setup = Setup()
        setup.tools.changeText("Shadow") { $0.shadow = .init(color: red, x: 1, y: 1, blur: 0) }
        setup.click(60, 60)
        let window = try #require(setup.controller.window)
        window.layoutIfNeeded()
        RunLoop.main.run(until: .now + 0.2)
        func wells(_ view: NSView) -> [NSColorWell] {
            (view as? NSColorWell).map { [$0] } ?? view.subviews.flatMap(wells)
        }
        let content = try #require(window.contentView)
        #expect(wells(content).count == 2, "text and shadow")
        #expect(!content.hasActiveColorWell)
        let typing = try #require(setup.tools.textEditor?.textView)
        typing.selectAll(nil)
        let panel = NSColorPanel.shared
        panel.color = .blue
        typing.changeColor(panel)
        #expect(setup.shown?.style.color == blue)
        let well = try #require(wells(content).last)
        well.activate(true)
        defer {
            well.deactivate()
            panel.orderOut(nil)
        }
        panel.color = .green
        typing.changeColor(panel)
        #expect(setup.shown?.style.color == blue)
    }
}
