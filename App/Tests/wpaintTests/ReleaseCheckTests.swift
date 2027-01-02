// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import PaintCore
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import wpaint

private let blue = Pixel(red: 0, green: 0, blue: 255)

/// A clear image with a red square on one layer and a blue one on another.
private func twoLayers() -> PaintDocument {
    var contents = PaintDocument(size: small, background: .clear)
    contents.draw { $0.fill(PixelRect(x: 2, y: 3, width: 8, height: 6), with: red); return $0.bounds }
    var pixels = Bitmap(size: small)
    pixels.fill(PixelRect(x: 20, y: 15, width: 10, height: 5), with: blue)
    contents.add(Layer(name: "Blue", content: .raster(pixels)))
    return contents
}

private func picture(of view: NSView) throws -> NSBitmapImageRep {
    let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: picture)
    return picture
}

private final class ChangeCounter: NSObject {
    nonisolated(unsafe) var count = 0

    nonisolated override func observeValue(
        forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) { count += 1 }
}

private struct Setup {
    let document: ImageDocument
    let settings: ToolSettings
    let controller: DocumentWindowController
    var canvas: CanvasView { controller.canvas }
    var layers: LayersModel { controller.layers }
    var undo: UndoManager { document.undoManager! }

    init(_ contents: PaintDocument = twoLayers(), tool: Tool = .selection) {
        document = makeDocument(contents)
        settings = makeSettings(tool)
        controller = DocumentWindowController(document: document, settings: settings)
    }

    func press(_ key: String) throws {
        canvas.keyDown(with: try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0)))
    }
}

/// The parts of the checks before a release that don't need a person, where no other test
/// covers them. The numbers are from the maintainer's own checklist.
@Suite(.serialized)
struct ReleaseCheckTests {
    // MARK: 6, printing

    @Test func thePrintOptionUpdatesThePreview() {
        _ = NSApplication.shared
        let key = PrintOptions.key, saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        let info = NSPrintInfo()
        let options = PrintOptions()
        options.representedObject = info
        // The print window watches the option in the same way.
        #expect(options.keyPathsForValuesAffectingPreview() == ["fits"])
        let observer = ChangeCounter()
        options.addObserver(observer, forKeyPath: "fits", context: nil)
        defer { options.removeObserver(observer, forKeyPath: "fits") }
        options.fits = true
        #expect(info.horizontalPagination == .fit && info.verticalPagination == .fit)
        options.fits = false
        #expect(info.horizontalPagination == .automatic && info.verticalPagination == .automatic)
        #expect(observer.count == 2)
    }

    // MARK: 7, pasting something large

    @Test func aLargePasteCanKeepTheCanvasSize() {
        let setup = Setup(PaintDocument(size: small))
        var large = Bitmap(width: 60, height: 30, fill: red)
        large.fill(PixelRect(x: 50, y: 0, width: 10, height: 30), with: blue)
        #expect(setup.canvas.tools.paste(large, at: .zero))
        #expect(setup.document.contents.size == small && setup.document.flattened[39, 5] == red)
        // Dragging it shows the part that was outside.
        #expect(setup.canvas.tools.mouseDown(at: CGPoint(x: 25.5, y: 15.5)), "away from the handles")
        setup.canvas.tools.mouseDragged(to: CGPoint(x: 5.5, y: 15.5))
        setup.canvas.tools.mouseUp()
        #expect(setup.document.flattened[39, 5] == blue && setup.document.flattened[29, 5] == red)
        #expect(setup.canvas.tools.confirmPending())
        #expect(setup.document.contents.size == small && setup.document.flattened[39, 5] == blue)
        setup.undo.undo()
        #expect(setup.document.flattened == Bitmap(size: small, fill: .white) && !setup.undo.canUndo)
    }

    // MARK: 8, settings

    @Test func gridChangesRedrawTheImageRightAway() throws {
        try withDefaults { defaults in
            let grid = GridSettings(defaults: defaults)
            let canvas = CanvasView(document: makeDocument(), settings: makeSettings(), grid: grid)
            let window = NSWindow(contentRect: canvas.frame, styleMask: [], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = canvas
            var last = try picture(of: canvas).tiffRepresentation
            let changes: [() -> Void] = [
                { grid.isShown = true; grid.spacing = 10 }, { grid.spacing = 15 }, { grid.color = red },
            ]
            for change in changes {
                canvas.needsDisplay = false
                change()
                #expect(canvas.needsDisplay)
                let new = try picture(of: canvas).tiffRepresentation
                #expect(new != last)
                last = new
            }
        }
    }

    // MARK: 10, pasting text

    @Test func pastedTextCanMatchTheStyle() throws {
        _ = NSApplication.shared
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let web = NSAttributedString(string: "Big link", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 40), .foregroundColor: NSColor.blue,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        pasteboard.clearContents()
        pasteboard.writeObjects([web])

        func paste(_ type: NSPasteboard.PasteboardType) throws -> [NSAttributedString.Key: Any] {
            let layer = Layer(name: "Text", text: TextContent("Text", .init(color: red)), at: PixelPoint(x: 0, y: 0))
            let text = TextEditor(layer, try #require(layer.text), style: .init()).textView
            text.selectAll(nil)
            #expect(text.readSelection(from: pasteboard, type: type) && text.string == "Big link")
            return try #require(text.textStorage).attributes(at: 0, effectiveRange: nil)
        }
        let plain = try paste(.string)
        #expect((plain[.font] as? NSFont)?.pointSize != 40 && plain[.underlineStyle] == nil)
        #expect((plain[.foregroundColor] as? NSColor).map { Pixel($0) } == red)
        #expect((try paste(.rtf)[.font] as? NSFont)?.pointSize == 40, "an ordinary paste keeps it")
    }

    // MARK: 12, tools

    @Test func keysChooseToolsAndOptions() throws {
        let setup = Setup()
        for tool in Tool.allCases.reversed() {
            try setup.press(String(tool.key))
            #expect(setup.settings.tool == tool)
        }
        setup.settings.width = 5
        try setup.press("]")
        try setup.press("]")
        try setup.press("[")
        #expect(setup.settings.width == 6)
        let old = (setup.settings.foreground, setup.settings.background)
        try setup.press("x")
        #expect(setup.settings.foreground == old.1 && setup.settings.background == old.0)
    }

    @Test func theZoomToolZoomsBothWays() {
        let setup = Setup(tool: .zoom)
        let scrollView = setup.controller.scrollView, start = scrollView.magnification
        #expect(setup.canvas.tools.mouseDown(at: CGPoint(x: 20, y: 15)))
        #expect(scrollView.magnification > start)
        #expect(setup.canvas.tools.mouseDown(at: CGPoint(x: 20, y: 15), modifiers: .option))
        #expect(scrollView.magnification == start && !setup.undo.canUndo)
    }

    // MARK: 13, exporting

    @Test func exportingTwoSeeThroughLayers() throws {
        let document = makeDocument(twoLayers())
        func export(_ format: ExportFormat) throws -> ImageDocument {
            let ext = format == .openRaster ? "ora" : try #require(format.type.preferredFilenameExtension)
            let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(ext)")
            defer { try? FileManager.default.removeItem(at: url) }
            let options = ExportOptions()
            options.format = format
            try document.export(to: url, options: options)
            let imported = ImageDocument()
            try imported.importFile(at: url)
            return imported
        }
        #expect(try export(.png).flattened == document.flattened)
        let jpeg = try export(.jpeg).flattened
        #expect(jpeg[38, 2].r > 245 && jpeg[38, 2].g > 245 && jpeg[38, 2].b > 245, "white behind")
        #expect(jpeg[5, 6].r > 200 && jpeg[5, 6].b < 60 && jpeg[25, 17].b > 200 && jpeg[25, 17].r < 60)
        let layered = try export(.openRaster)
        #expect(layered.contents.layers.map(\.name) == document.contents.layers.map(\.name))
        #expect(layered.contents.layers.map(\.bitmap) == document.contents.layers.map(\.bitmap))
    }

    // MARK: 14, the Image menu

    @Test func everyImageCommandCanBeUndone() {
        let setup = Setup()
        let original = setup.document.contents.layers, image = setup.document.flattened
        func resize(_ kind: ResizeDialog.Kind) {
            let model = ResizeDialog.Model(kind: kind, original: small)
            model.width = 80
            setup.document.perform("Resize") { model.apply(to: &$0, background: .white) }
        }
        let c = setup.controller
        let commands: [(String, PixelSize, () -> Void)] = [
            ("Image Size", PixelSize(width: 80, height: 60), { resize(.image) }),
            ("Canvas Size", PixelSize(width: 80, height: 30), { resize(.canvas) }),
            ("Crop", PixelSize(width: 21, height: 11), {
                _ = c.canvas.tools.mouseDown(at: CGPoint(x: 5.5, y: 5.5))
                c.canvas.tools.mouseDragged(to: CGPoint(x: 25.5, y: 15.5))
                c.canvas.tools.mouseUp()
                c.cropToSelection(nil)
            }),
            ("Flip Horizontal", small, { c.flipImageHorizontal(nil) }),
            ("Flip Vertical", small, { c.flipImageVertical(nil) }),
            ("Rotate Right", PixelSize(width: 30, height: 40), { c.rotateImageRight(nil) }),
            ("Rotate Left", PixelSize(width: 30, height: 40), { c.rotateImageLeft(nil) }),
            ("Invert Colors", small, { c.invertColors(nil) }),
        ]
        for (name, size, command) in commands {
            command()
            #expect(setup.document.contents.size == size, "\(name)")
            #expect(setup.document.flattened != image, "\(name)")
            if name == "Invert Colors" {
                #expect(setup.document.contents.layers[0] == original[0], "only the current layer")
            } else if name != "Canvas Size" && name != "Crop" {
                for (new, old) in zip(setup.document.contents.layers, original) {
                    #expect(new.bitmap != old.bitmap, "\(name) changes every layer")
                }
            }
            setup.undo.undo()
            #expect(setup.document.contents.size == small && setup.document.contents.layers == original, "\(name)")
            #expect(setup.document.flattened == image && !setup.undo.canUndo, "\(name)")
        }
    }

    // MARK: 15, the Layer menu

    @Test func layerCommandsLeaveOtherLayersAlone() {
        var contents = twoLayers()
        var pixels = Bitmap(size: small)
        pixels.fill(PixelRect(x: 6, y: 5, width: 20, height: 12), with: .black)
        contents.add(Layer(name: "Top", content: .raster(pixels)))
        let setup = Setup(contents)
        let c = setup.controller, original = setup.document.contents.layers
        setup.layers.activate(original[1].id)

        // Not symmetrical, so that flipping shows.
        setup.document.perform("Mark") {
            $0.draw { $0.fill(PixelRect(x: 20, y: 15, width: 2, height: 2), with: red); return $0.bounds }
        }
        let middle = setup.document.contents.layers[1].bitmap
        for command in [c.flipLayerHorizontal, c.flipLayerVertical, c.rotateLayer] {
            command(nil)
            let layers = setup.document.contents.layers
            #expect(layers[1].bitmap != middle && layers[0] == original[0] && layers[2] == original[2])
            setup.undo.undo()
            #expect(setup.document.contents.layers[1].bitmap == middle)
        }
        c.moveLayerUp(nil)
        #expect(setup.document.contents.layers.map(\.name) == ["Background", "Top", "Blue"])
        #expect(setup.document.contents.layers.map(\.bitmap) == [original[0].bitmap, original[2].bitmap, middle])
        c.moveLayerDown(nil)

        let image = setup.document.flattened
        c.mergeDown(nil)
        #expect(setup.document.contents.layers.count == 2 && setup.document.flattened == image)
        c.mergeVisible(nil)
        #expect(setup.document.contents.layers.count == 1 && setup.document.flattened == image)
    }

    // MARK: 16, Copy Merged

    @Test func copyMergedLeavesOutHiddenLayers() throws {
        let setup = Setup()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        setup.layers.add()
        setup.document.draw { $0.fill($0.bounds, with: .black); return $0.bounds }
        setup.layers.toggleVisibility(of: setup.layers.activeID)
        #expect(setup.canvas.copyMerged(to: pasteboard))
        // Other apps take whichever of these they know.
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            let pixels = try ImageFile.decode(try #require(pasteboard.data(forType: type)))
            #expect(pixels[5, 5] == red && pixels[25, 17] == blue && pixels[38, 2] == .clear)
        }
    }

    // MARK: 17, Dark Mode

    /// Draws each window in one appearance. Set WPAINT_PICTURES to a folder to look at them.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func windowsAreReadable(in name: NSAppearance.Name) throws {
        let setup = Setup(tool: .rectangle)
        let window = try #require(setup.controller.window)
        let newImage = NewImageDialog(model: .init(choices: .init(), color: .white)) { _ in }
        func host(_ view: some View) -> NSWindow { NSWindow(contentViewController: NSHostingController(rootView: view)) }
        // Finished text, and more being typed.
        let typing = Setup(PaintDocument(size: PixelSize(width: 300, height: 200)), tool: .text)
        for (i, words) in ["Finished text", "Being typed\nfjÅg 日本 🎨"].enumerated() {
            let point = CGPoint(x: 40, y: 50 + i * 60)
            #expect(typing.controller.canvas.tools.mouseDown(at: point))
            typing.controller.canvas.tools.mouseUp()
            let editor = try #require(typing.controller.canvas.tools.textEditor)
            editor.textView.insertText(words, replacementRange: NSRange(location: 0, length: 0))
            if i == 0 { typing.controller.canvas.tools.finishPending() }
        }
        typing.controller.scrollView.setZoom(2)
        // Finished text with every effect.
        var styled = TextContent("Text", .init(fontSize: 60))
        styled.boxWidth = 150
        styled.outline = .init(color: blue, width: 2)
        styled.shadow = .init(color: .black, x: 3, y: 3, blur: 3)
        var contents = PaintDocument(size: PixelSize(width: 300, height: 200))
        contents.add(Layer(name: "Text", text: styled, at: PixelPoint(x: 30, y: 30)))
        let finished = Setup(contents, tool: .text)
        // The smallest window, and Free Transform.
        let narrow = Setup(contents, tool: .text)
        narrow.controller.window?.setContentSize(NSSize(width: 700, height: 440))
        let turning = Setup(tool: .selection)
        turning.controller.freeTransform(nil)
        #expect(turning.canvas.tools.status.isTransforming)
        let windows: [(String, NSWindow)] = [
            ("effects", try #require(finished.controller.window)), ("narrow", try #require(narrow.controller.window)),
            ("transform", try #require(turning.controller.window)),
            ("fonts", NSWindow(contentViewController: FontPicker(current: "Helvetica", tools: setup.canvas.tools))),
            ("window", window), ("typing", try #require(typing.controller.window)), ("new", host(newImage)),
            ("image-size", host(ResizeDialog(model: .init(kind: .image, original: small)) { _ in })),
            ("canvas-size", host(ResizeDialog(model: .init(kind: .canvas, original: small)) { _ in })),
            ("export", host(ExportOptionsView(options: ExportOptions(), layerCount: 2))),
            ("settings", SettingsView.makeWindow()),
        ]
        for (title, window) in windows {
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: name)
            window.layoutIfNeeded()
            RunLoop.main.run(until: .now + 0.1)
            let view = try #require(window.contentView?.superview)
            let picture = try picture(of: view)
            let pixels = try ImageFile.decode(try #require(picture.tiffRepresentation))
            func brightness(_ x: Int, _ y: Int) -> Int { (Int(pixels[x, y].r) + Int(pixels[x, y].g) + Int(pixels[x, y].b)) / 3 }
            let back = brightness(6, pixels.height - 24)
            #expect(name == .aqua ? back > 200 : back < 60, "\(title) has the wrong background")
            var ink = 0
            for y in stride(from: 0, to: pixels.height, by: 2) {
                for x in stride(from: 0, to: pixels.width, by: 2) where abs(brightness(x, y) - back) > 120 { ink += 1 }
            }
            #expect(ink > 100, "\(title) has text that stands out")
            if let folder = ProcessInfo.processInfo.environment["WPAINT_PICTURES"] {
                let url = URL(filePath: folder).appending(path: "\(title)-\(name.rawValue).png")
                try picture.representation(using: .png, properties: [:])?.write(to: url)
            }
        }
    }

    // MARK: 18, a large photo

    @Test func drawingOnALargePhotoKeepsUp() {
        let size = PixelSize(width: 4000, height: 3000)
        let setup = Setup(PaintDocument(size: size), tool: .brush)
        setup.settings.width = 50
        let tools = setup.canvas.tools
        let clock = ContinuousClock()
        var times: [Duration] = []
        times.append(clock.measure { _ = tools.mouseDown(at: CGPoint(x: 100, y: 100)) })
        for i in 1...60 {
            let point = CGPoint(x: 100 + i * 60, y: 1500 + Int(1300 * sin(Double(i) / 5)))
            times.append(clock.measure { tools.mouseDragged(to: point) })
        }
        let end = clock.measure { tools.mouseUp() }
        let undo = clock.measure { setup.undo.undo() }
        // A new frame every 1/60 second. These are far above the usual times, even without
        // optimization, so that a busy Mac doesn't fail them.
        #expect(times.sorted()[30] < .milliseconds(16), "\(times.sorted()[30]) for each movement")
        #expect(end < .seconds(2) && undo < .seconds(10), "\(end) to finish, \(undo) to undo")
    }

    /// The mouse can report many positions for each time the screen is updated.
    @Test(arguments: [Tool.brush, .line])
    func dragsKeepUpWithAFastMouse(tool: Tool) throws {
        let setup = Setup(PaintDocument(size: PixelSize(width: 400, height: 300)), tool: tool)
        let window = setup.controller.window!
        window.layoutIfNeeded()
        func event(_ type: NSEvent.EventType, _ x: Double, _ y: Double) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: setup.canvas.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1))
        }
        // Down to the middle and up again, so that leaving out positions would show.
        var events = try (1...300).map { i in
            try event(.leftMouseDragged, 20.5 + Double(i), i <= 150 ? 20.5 + Double(i) : 320.5 - Double(i))
        }
        events.append(try event(.leftMouseUp, 320.5, 20.5))
        // Ten arrive during each update of the screen.
        var updates = 0, waiting = 0
        setup.canvas.nextDragEvent = { until in
            if until > .now {
                updates += 1
                waiting = 10
            }
            guard waiting > 0 else { return nil }
            waiting -= 1
            return events.removeFirst()
        }
        setup.canvas.mouseDown(with: try event(.leftMouseDown, 20.5, 20.5))
        #expect(events.isEmpty && updates == 31)
        let image = setup.document.flattened
        #expect(image[20, 20] == red && image[320, 20] == red)
        #expect(image[170, 170] == (tool == .brush ? red : .white), "a brush follows every position")
        #expect(image[170, 20] == (tool == .brush ? .white : red))
        #expect(NSEvent.isMouseCoalescingEnabled && setup.undo.canUndo)
    }

    @Test func aZoomedOutImageHasNoSeams() {
        let photo = PixelSize(width: 1500, height: 1100)
        var image = Bitmap(size: photo, fill: .white)
        for i in 0..<100 {
            image.fill(PixelRect(x: i * 13, y: i * 11, width: 90, height: 5), with: i % 2 == 0 ? red : blue)
        }
        let whole = image.scaled(by: 0.85, area: PixelRect(x: 0, y: 0, width: 1275, height: 935))
        let area = PixelRect(x: 301, y: 207, width: 90, height: 70)
        let part = image.scaled(by: 0.85, area: area)
        var worst = 0
        for y in 0..<area.height { for x in 0..<area.width {
            let a = part[x, y], b = whole[area.x + x, area.y + y]
            worst = max(worst, abs(Int(a.r) - Int(b.r)), abs(Int(a.g) - Int(b.g)), abs(Int(a.b) - Int(b.b)))
        } }
        #expect(worst <= 2, "redrawing a part matches the rest")
    }

    @Test func aZoomedOutImageIsTheRightWayUp() throws {
        var contents = PaintDocument(size: PixelSize(width: 400, height: 300))
        contents.draw { $0.fill(PixelRect(x: 0, y: 0, width: 200, height: 100), with: red); return $0.bounds }
        let setup = Setup(contents)
        setup.controller.window!.layoutIfNeeded()
        setup.controller.scrollView.setZoom(0.5)
        let picture = try picture(of: setup.canvas)
        func green(_ x: Double, _ y: Double) -> CGFloat {
            let x = Int(x * Double(picture.pixelsWide)), y = Int(y * Double(picture.pixelsHigh))
            return picture.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.greenComponent ?? -1
        }
        #expect(green(0.1, 0.1) < 0.3 && green(0.45, 0.3) < 0.3)
        #expect(green(0.55, 0.1) > 0.9 && green(0.1, 0.4) > 0.9 && green(0.1, 0.9) > 0.9)
    }

    // MARK: 19, VoiceOver

    @Test func everyToolIsNamedForVoiceOver() {
        let setup = Setup(tool: .rectangle)
        // SwiftUI only describes its views when something like VoiceOver is running.
        _ = NSApp.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
        setup.controller.window!.layoutIfNeeded()
        RunLoop.main.run(until: .now + 0.2)
        var labels: [String] = []
        func visit(_ element: Any, _ depth: Int) {
            guard depth < 40, let element = element as? NSObject else { return }
            func ask(_ name: String) -> Any? {
                let selector = NSSelectorFromString(name)
                return element.responds(to: selector) ? element.perform(selector)?.takeUnretainedValue() : nil
            }
            if let label = ask("accessibilityLabel") as? String, !label.isEmpty { labels.append(label) }
            for child in ask("accessibilityChildren") as? [Any] ?? [] { visit(child, depth + 1) }
        }
        visit(setup.controller.window!.contentView!, 0)
        #expect(labels.contains("Width") && labels.contains("Style"))
        for tool in Tool.allCases { #expect(labels.contains(tool.name), "\(tool.name)") }
        for name in [
            "Drawing color", "Background color", "Swap colors", "Canvas", "Layers", "Blend mode", "Opacity",
            "Lock transparency", "New Layer", "Merge Down", "Delete Layer",
        ] { #expect(labels.contains(name), "\(name)") }

        // The bar has other controls for text.
        var contents = PaintDocument(size: small)
        contents.add(Layer(name: "Text", text: TextContent("Text"), at: PixelPoint(x: 1, y: 1)))
        let text = Setup(contents, tool: .text)
        text.controller.window!.layoutIfNeeded()
        RunLoop.main.run(until: .now + 0.2)
        labels = []
        visit(text.controller.window!.contentView!, 0)
        for name in ["Text color", "Font", "Font style", "Size", "Alignment", "Line spacing", "Wrap lines", "Outline", "Shadow"] {
            #expect(labels.contains(name), "\(name)")
        }
    }

    // MARK: 23, the copy for crashes

    @Test func unsavedChangesAreKeptApartFromTheFile() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).wpaint")
        defer { try? FileManager.default.removeItem(at: url) }
        let document = makeDocument()
        let type = UTType.wpaintProject.identifier
        try await document.save(to: url, ofType: type, for: .saveAsOperation)
        document.perform("Fill") { $0.draw { $0.fill($0.bounds, with: red); return $0.bounds } }
        let problem: (any Error)? = await withCheckedContinuation { done in
            document.autosave(withImplicitCancellability: false) { done.resume(returning: $0) }
        }
        #expect(problem == nil)
        let copy = try #require(document.autosavedContentsFileURL)
        defer { try? FileManager.default.removeItem(at: copy) }
        #expect(copy != url)

        let recovered = ImageDocument(), saved = ImageDocument()
        try recovered.read(from: copy, ofType: type)
        try saved.read(from: url, ofType: type)
        #expect(recovered.flattened[5, 5] == red && saved.flattened[5, 5] == .white)
        #expect(document.isDocumentEdited, "closing still asks")
    }
}

extension NSView {
    fileprivate var descendants: [NSView] { subviews + subviews.flatMap(\.descendants) }
}
