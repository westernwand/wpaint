// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Observation
import PaintCore

/// Turns mouse input on one canvas into changes to its document.
///
/// Positions arrive in canvas coordinates. The tools work in the active layer's own
/// pixels, so they also work on layers that have been moved, scaled or rotated.
final class ToolController {
    /// A preview that is redrawn from scratch on every mouse movement.
    private struct Preview {
        /// The layer without the preview.
        let base: Bitmap
        /// The part of the layer that the preview last covered.
        var area = PixelRect.empty
    }

    private struct Curve {
        var start: PixelPoint
        var end: PixelPoint
        var bends: [PixelPoint] = []
        var paint: Paint

        /// A single bend pulls on both ends, unless another one is still to come.
        func shape(isSingle: Bool) -> Shape {
            .curve(
                from: start, to: end, control1: bends.first ?? start,
                control2: bends.count == 1 && !isSingle ? end : bends.last ?? end)
        }
    }

    private enum CurvePoint {
        case start, end, bend(Int)
    }

    /// A text box that is open on the canvas.
    private struct Typing {
        let editor: TextEditor
        let layer: Layer.ID
        let isNew: Bool
        /// The text before any typing.
        let start: TextContent
    }

    /// Pixels that Free Transform has lifted off the layer, or a whole text layer.
    private struct Transforming {
        var pixels: Bitmap
        /// Where they are on the canvas.
        var transform: LayerTransform
        /// To bring back if the transform is cancelled.
        var selection: Selection?
        /// Text isn't lifted off. Its layer is transformed instead, and drawn again at the end.
        var isText = false
    }

    /// What the mouse is doing while its button is down.
    private enum Drag {
        case stroke
        case spray(Paint, PixelPoint)
        case shape(start: PixelPoint, stroke: Paint?, fill: Paint?)
        case curve(CurvePoint)
        case transform(TransformGrip, start: LayerTransform, from: CGPoint)
        case pickColor(forBackground: Bool)
        case select(from: PixelPoint)
        /// Canvas positions, and the new text's colour.
        case textBox(from: CGPoint, to: CGPoint, Pixel)
        /// The offset is from the selection's corner to the mouse.
        case move(dx: Int, dy: Int)
    }

    /// Something that carries on between clicks, inside an open undo step.
    private enum Pending {
        case curve(Curve)
        case text(Typing)
        case transform(Transforming)
        /// The text inspector is changing a layer. Further changes of the same kind join the
        /// step, until a moment has passed or something else happens.
        case adjust(Layer.ID, name: String)
    }

    private let document: ImageDocument
    let settings: ToolSettings
    private var drag: Drag? {
        didSet {
            if case .textBox = drag { onSelectionChange?() } else if case .textBox = oldValue { onSelectionChange?() }
        }
    }
    /// Kept outside `drag`, so that it can change without its pixels being copied.
    private var stroke: BrushStroke?
    private var pending: Pending? {
        didSet {
            let isTransforming = if case .transform = pending { true } else { false }
            if status.isTransforming != isTransforming { status.isTransforming = isTransforming }
            let isText = if case .transform(let state) = pending { state.isText } else { false }
            if status.isTransformingText != isText { status.isTransformingText = isText }
            let isTyping = textEditor != nil
            if status.isTyping != isTyping { status.isTyping = isTyping }
            onPendingChange?()
            refreshTextStatus()
        }
    }
    private var adjustmentTimer: Timer?
    /// The text as it was before `tryFont`, and the style for new text.
    private var untried: (text: TextContent, style: TextContent.Style)?
    private var preview: Preview?
    /// The last text layer that `selectionLayer` turned into pixels.
    private var textPixels: (text: Layer, canvas: PixelSize, pixels: Layer)?

    private(set) var selection: Selection? {
        didSet { onSelectionChange?() }
    }

    var onSelectionChange: (() -> Void)?
    var onPendingChange: (() -> Void)?
    /// The canvas's zoom level, so that points are as easy to grab at every size.
    var zoomLevel: (() -> CGFloat)?
    let status = ToolStatus()
    /// Called after a number was typed into the text inspector.
    var onTextOptionEntered: (() -> Void)?
    /// Asks whether fonts that this Mac doesn't have may be replaced.
    var askAboutFonts: ((_ names: [String], _ answer: @escaping (Bool) -> Void) -> Void)?
    /// Zooms in or out around a canvas position.
    var zoom: ((_ zoomIn: Bool, _ point: CGPoint) -> Void)?

    init(document: ImageDocument, settings: ToolSettings) {
        self.document = document
        self.settings = settings
    }

    // MARK: Mouse

    var isDragging: Bool { drag != nil }

    /// Whether `tick` should be called 50 times a second while the button is down.
    var needsTicks: Bool {
        if case .spray = drag { true } else { false }
    }

    /// Whether every position of the mouse matters, and not only the latest.
    var needsEveryPosition: Bool {
        if case .stroke = drag { true } else { false }
    }

    /// Returns false if the tool can't be used here.
    func mouseDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags = []) -> Bool {
        finishAdjusting()
        // Holding Option swaps the two colours, as in the original.
        let isSwapped = modifiers.contains(.option)
        let primary = isSwapped ? settings.background : settings.foreground
        let secondary = isSwapped ? settings.foreground : settings.background

        if case .transform(let state) = pending {
            let grip = TransformGrip(
                at: point, on: state.transform, size: state.pixels.size, zoom: zoomLevel?() ?? 1)
            drag = .transform(grip, start: state.transform, from: point)
            return true
        }

        switch settings.tool {
        case .zoom:
            zoom?(!isSwapped, point)
            return true
        case .eyedropper:
            drag = .pickColor(forBackground: isSwapped)
            pickColor(at: point, forBackground: isSwapped)
            return true
        case .text:
            if pending != nil {
                // A click next to the text box finishes it.
                finishPending()
            } else if let layer = textLayer(at: point) {
                guard !layer.isLocked else { return false }
                editText(of: layer.id, at: point)
            } else {
                drag = .textBox(from: point, to: point, primary)
            }
            return true
        default:
            break
        }

        let layer = selectionLayer, isText = document.contents.activeLayer.text != nil
        guard layer.isVisible, !layer.isLocked, let pixel = layer.pixel(at: point),
            !isText || settings.tool.selects
        else { return false }
        func paint(_ color: Pixel) -> Paint { Paint(.color(color), preservesAlpha: layer.locksTransparency) }
        switch settings.tool {
        case .brush:
            startStroke(paint(primary), at: point)
        case .eraser:
            guard !layer.locksTransparency else { return false }
            startStroke(.erase, at: point)
        case .airbrush:
            document.beginStep(settings.tool.name)
            drag = .spray(paint(primary), pixel)
            tick()
        case .fill:
            document.beginStep(settings.tool.name)
            document.draw { $0.floodFill(from: pixel, with: paint(primary), tolerance: settings.tolerance) }
            document.endStep()
        case .line:
            startShape(at: point, stroke: paint(primary), fill: nil)
        case .rectangle, .roundedRectangle, .ellipse:
            switch settings.fillStyle {
            case .outline: startShape(at: point, stroke: paint(primary), fill: nil)
            case .fill: startShape(at: point, stroke: nil, fill: paint(primary))
            case .both: startShape(at: point, stroke: paint(primary), fill: paint(secondary))
            }
        case .curve:
            if case .curve(var curve) = pending {
                if let grabbed = curvePoint(near: point) {
                    drag = .curve(grabbed)
                    return true
                }
                if curve.bends.count < settings.curveBends {
                    curve.bends.append(pixel)
                    pending = .curve(curve)
                    drag = .curve(.bend(curve.bends.count - 1))
                    mouseDragged(to: point, modifiers: modifiers)
                    return true
                }
                // The curve is complete, so this starts another one.
                finishPending()
            }
            document.beginStep(settings.tool.name)
            preview = Preview(base: document.contents.activeLayer.bitmap)
            pending = .curve(Curve(start: pixel, end: pixel, paint: paint(primary)))
            drag = .curve(.end)
            mouseDragged(to: point, modifiers: modifiers)
        case .selection, .floodSelection:
            if let selection, selection.region.contains(pixel) {
                guard !isText else { return false }
                pickUpSelection(copying: isSwapped)
                drag = .move(dx: pixel.x - selection.area.x, dy: pixel.y - selection.area.y)
            } else if settings.tool == .floodSelection {
                selectSimilar(from: pixel)
            } else {
                selection = nil
                drag = .select(from: pixel)
            }
        case .text, .zoom, .eyedropper:
            break
        }
        return true
    }

    func mouseDragged(to point: CGPoint, modifiers: NSEvent.ModifierFlags = []) {
        guard let drag else { return }
        if case .pickColor(let forBackground) = drag {
            pickColor(at: point, forBackground: forBackground)
            return
        }
        if case .textBox(let start, _, let color) = drag {
            self.drag = .textBox(from: start, to: point, color)
            return
        }
        let isSnapping = modifiers.contains(.shift)
        if case .transform(let grip, let start, let origin) = drag {
            guard case .transform(let state) = pending else { return }
            show(grip.dragged(start, size: state.pixels.size, from: origin, to: point, isSnapping: isSnapping))
            return
        }
        guard var pixel = selectionLayer.pixel(at: point) else { return }

        switch drag {
        case .stroke:
            document.draw { stroke?.move(to: pixel, on: &$0) ?? .empty }
        case .spray(let paint, _):
            self.drag = .spray(paint, pixel)
        case .shape(let start, let stroke, let fill):
            if isSnapping {
                pixel = settings.tool == .line
                    ? pixel.snappedToLine(from: start) : pixel.snappedToSquare(from: start)
            }
            let shape: Shape = switch settings.tool {
            case .rectangle: .rectangle(from: start, to: pixel)
            case .roundedRectangle: .roundedRectangle(from: start, to: pixel)
            case .ellipse: .ellipse(from: start, to: pixel)
            default: .line(from: start, to: pixel)
            }
            show { $0.draw(shape, stroke: stroke, fill: fill, width: self.settings.width) }
        case .curve(let moved):
            guard case .curve(var curve) = pending else { return }
            switch moved {
            case .start: curve.start = isSnapping ? pixel.snappedToLine(from: curve.end) : pixel
            case .end: curve.end = isSnapping ? pixel.snappedToLine(from: curve.start) : pixel
            case .bend(let i): curve.bends[i] = pixel
            }
            pending = .curve(curve)
            refreshPending()
        case .select(let start):
            // The drag can start and end outside the canvas.
            let area = PixelRect(from: start, to: pixel).intersection(selectableArea)
            // A click without a drag only removes the old selection.
            selection = start == pixel ? nil : Selection(PixelRegion(area))
        case .move(let dx, let dy):
            moveSelection(to: PixelPoint(x: pixel.x - dx, y: pixel.y - dy))
        case .pickColor, .transform, .textBox:
            break
        }
    }

    /// Continues an airbrush that is being held down.
    func tick() {
        guard case .spray(let paint, let pixel) = drag else { return }
        let airbrush = Airbrush(width: settings.width)
        document.draw { airbrush.spray(paint, at: pixel, on: &$0) }
    }

    func mouseUp() {
        defer { drag = nil }
        switch drag {
        case .stroke, .spray, .shape, .move:
            preview = nil
            stroke = nil
            document.endStep()
        case .curve:
            guard case .curve(let curve) = pending else { return }
            // A click without a drag.
            if curve.bends.isEmpty && curve.start == curve.end { cancelPending() }
        case .textBox(let start, let end, let color):
            drag = nil
            startText(in: CGRect(from: start, to: end), color: color)
        case .pickColor, .select, .transform, nil:
            break
        }
    }

    // MARK: Tools

    private func startStroke(_ paint: Paint, at point: CGPoint) {
        let bitmap = document.contents.activeLayer.bitmap
        document.beginStep(settings.tool.name)
        stroke = BrushStroke(on: bitmap, paint: paint, width: settings.width)
        drag = .stroke
        mouseDragged(to: point)
    }

    private func startShape(at point: CGPoint, stroke: Paint?, fill: Paint?) {
        let layer = document.contents.activeLayer
        guard let pixel = layer.pixel(at: point) else { return }
        document.beginStep(settings.tool.name)
        preview = Preview(base: layer.bitmap)
        drag = .shape(start: pixel, stroke: stroke, fill: fill)
        mouseDragged(to: point)
    }

    /// Replaces the last preview with a new one.
    private func show(_ body: (inout Bitmap) -> PixelRect) {
        guard var preview else { return }
        document.draw { bitmap in
            bitmap.copy(preview.area, from: preview.base)
            let old = preview.area
            preview.area = body(&bitmap)
            return old.union(preview.area)
        }
        self.preview = preview
    }

    private func pickColor(at point: CGPoint, forBackground: Bool) {
        guard abs(point.x) < 1e6, abs(point.y) < 1e6 else { return }
        let pixel = PixelPoint(x: Int(point.x.rounded(.down)), y: Int(point.y.rounded(.down)))
        guard let color = document.contents.color(at: pixel, from: settings.colorSource) else { return }
        if forBackground { settings.background = color } else { settings.foreground = color }
    }

    // MARK: Text

    /// The text box that is open on the canvas.
    var textEditor: TextEditor? {
        if case .text(let typing) = pending { typing.editor } else { nil }
    }

    /// The box that is being dragged for new text, on the canvas.
    var textBox: CGRect? {
        if case .textBox(let start, let end, _) = drag { CGRect(from: start, to: end) } else { nil }
    }

    /// The topmost visible text at a canvas position.
    private func textLayer(at point: CGPoint) -> Layer? {
        document.contents.layers.last { layer in
            guard layer.isVisible, let corners = layer.textCorners else { return false }
            let path = CGMutablePath()
            path.addLines(between: corners)
            path.closeSubpath()
            return path.contains(point)
        }
    }

    /// Opens a text box on a new layer. It wraps at the width of `box`, unless that is only
    /// a click.
    private func startText(in box: CGRect, color: Pixel) {
        var style = settings.textStyle
        style.color = color
        var text = TextContent(runs: [])
        var corner = box.origin
        if box.width * (zoomLevel?() ?? 1) >= 10 {
            text.boxWidth = box.width.rounded()
        } else {
            // The middle of the line goes where the mouse was clicked.
            corner.y -= TextContent("x", style).measured.size.height / 2
        }
        selection = nil
        document.beginStep(Tool.text.name)
        let position = PixelPoint(x: Int(corner.x.rounded()), y: Int(corner.y.rounded()))
        let layer = Layer(name: Tool.text.name, text: text, at: position)
        document.addLayer(layer)
        startTyping(on: layer, text, style: style, isNew: true)
    }

    /// Opens an existing text layer for typing.
    private func editText(of id: Layer.ID, at point: CGPoint) {
        guard let index = document.contents.index(of: id) else { return }
        withFonts(of: [document.contents.layers[index]]) { [weak self] in
            // It may have changed while the user was asked about its fonts.
            guard let self, let index = document.contents.index(of: id) else { return }
            let layer = document.contents.layers[index]
            guard let text = layer.text, layer.isVisible, !layer.isLocked else { return }
            finishPending()
            activate(id)
            selection = nil
            document.beginStep("Edit Text")
            // The text box shows it meanwhile.
            document.updateLayer(id) { $0.setText(TextContent("")) }
            startTyping(on: layer, text, style: settings.textStyle, isNew: false)
            textEditor?.placeCursor(at: point)
        }
    }

    private func startTyping(on layer: Layer, _ text: TextContent, style: TextContent.Style, isNew: Bool) {
        let editor = TextEditor(layer, text, style: style)
        editor.textView.onFinish = { [weak self] in self?.finishPending() }
        editor.textView.onCancel = { [weak self] in self?.cancelPending() }
        editor.onChange = { [weak self] in self?.refreshTextStatus() }
        pending = .text(Typing(editor: editor, layer: layer.id, isNew: isNew, start: editor.content))
    }

    /// Puts the typed text on its layer. Without any, the layer goes away.
    private func apply(_ typing: Typing, _ text: TextContent) {
        let isEmpty = text.string.allSatisfy(\.isWhitespace)
        if typing.isNew ? isEmpty : text == typing.start {
            document.cancelStep()
            return
        }
        if isEmpty && document.contents.layers.count > 1 {
            document.changeImage { document in _ = document.remove(typing.layer) }
        } else {
            document.updateLayer(typing.layer) { layer in
                // The name follows the text, until the user chooses another.
                if typing.isNew || layer.name == typing.start.layerName { layer.name = text.layerName }
                layer.setText(text)
            }
            if let style = text.runs.last?.style { settings.textStyle = style }
        }
        document.endStep()
    }

    // MARK: Text inspector

    /// Tells the inspector what the active text looks like now.
    func refreshTextStatus() {
        let layer = document.contents.activeLayer
        var new: TextInspector.Contents?
        if let editor = textEditor {
            let text = editor.content
            new = .init(text: text, style: editor.chosenStyle, isLocked: false)
        } else if let text = layer.text {
            new = .init(text: text, style: text.runs.first?.style ?? settings.textStyle, isLocked: layer.isLocked)
        }
        // The words don't matter to it.
        new?.text.runs = []
        if status.text != new { status.text = new }
    }

    /// How wide the active text is, for a box that fits it.
    var textWidth: Double {
        let text = textEditor?.content ?? document.contents.activeLayer.text
        return max((text?.measured.size.width ?? 0).rounded(.up), 20)
    }

    /// Changes the look of the active text, apart from its letters' styles.
    func changeText(_ name: String, _ change: (inout TextContent) -> Void) {
        if let textEditor { return textEditor.changeSettings(name, change) }
        adjust(name, change)
    }

    /// Changes the style of the selected letters, or of all of them.
    func changeTextStyle(_ name: String, _ change: (inout TextContent.Style) -> Void) {
        if let textEditor { return textEditor.changeStyle(change) }
        adjust(name) { text in
            for i in text.runs.indices { change(&text.runs[i].style) }
        }
    }

    private func adjust(_ name: String, _ change: (inout TextContent) -> Void) {
        let layer = document.contents.activeLayer
        guard var text = layer.text, !layer.isLocked else { return }
        change(&text)
        guard text != layer.text else { return }
        let missing = text.missingFonts
        guard !missing.isEmpty, let askAboutFonts else { return show(text, on: layer.id, name) }
        finishPending()
        askAboutFonts(missing) { [weak self] isAllowed in
            guard let self, isAllowed, document.contents.activeLayer == layer else { return }
            // From now on they really are the other fonts, so there is nothing left to ask.
            for i in text.runs.indices { text.runs[i].style.replaceMissingFont() }
            show(text, on: layer.id, name)
        }
    }

    private func show(_ text: TextContent, on id: Layer.ID, _ name: String) {
        if case .adjust(id, name) = pending {} else {
            finishPending()
            selection = nil
            document.beginStep(name)
            pending = .adjust(id, name: name)
        }
        document.updateLayer(id) { $0.setText(text) }
        if let style = text.runs.last?.style { settings.textStyle = style }
        refreshTextStatus()
        adjustmentTimer?.invalidate()
        let timer = Timer(timeInterval: 0.8, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishAdjusting() }
        }
        // Dragging a slider doesn't stop this one, so a pause in a drag ends the step too.
        RunLoop.main.add(timer, forMode: .common)
        adjustmentTimer = timer
    }

    /// Shows the active text in a font, which only counts once `finishTryingFont` keeps it.
    /// Nil shows the text's own fonts again.
    func tryFont(_ family: String?) {
        if let textEditor { return textEditor.tryFont(family) }
        let layer = document.contents.activeLayer
        if untried == nil {
            guard family != nil, let text = layer.text, !layer.isLocked else { return }
            finishPending()
            selection = nil
            document.beginStep("Font")
            pending = .adjust(layer.id, name: "Font")
            untried = (text, settings.textStyle)
        }
        guard var (text, style) = untried else { return }
        if let family {
            for i in text.runs.indices { text.runs[i].style.setFamily(family) }
            style = text.runs.last?.style ?? style
        }
        document.updateLayer(layer.id) { $0.setText(text) }
        settings.textStyle = style
        refreshTextStatus()
    }

    func finishTryingFont(keeps: Bool) {
        if let textEditor { return textEditor.finishTryingFont(keeps: keeps) }
        // Something else may have kept it already, such as saving.
        guard let untried else { return }
        if keeps { return finishAdjusting() }
        self.untried = nil
        settings.textStyle = untried.style
        pending = nil
        document.cancelStep()
        refreshTextStatus()
    }

    /// The inspector's change that can still go on, for the Undo menu.
    var adjustmentName: String? {
        if case .adjust(_, let name) = pending { name } else { nil }
    }

    /// Makes the inspector's last change an undo step of its own.
    func finishAdjusting() {
        guard adjustmentName != nil else { return }
        adjustmentTimer?.invalidate()
        adjustmentTimer = nil
        untried = nil
        pending = nil
        document.endStep()
    }

    /// Does something that draws layers' text again. If this Mac doesn't have their fonts, it
    /// asks first, because others will take their place.
    func withFonts(of layers: [Layer], _ body: @escaping () -> Void) {
        let missing = Set(layers.compactMap(\.text).flatMap(\.missingFonts)).sorted()
        guard !missing.isEmpty, let askAboutFonts else { return body() }
        askAboutFonts(missing) { if $0 { body() } }
    }

    // MARK: Curve

    /// The points of the unfinished curve, on the canvas.
    var curveHandles: CurveHandlesView.Handles? {
        guard case .curve(let curve) = pending else { return nil }
        let layer = document.contents.activeLayer
        func center(of pixel: PixelPoint) -> CGPoint {
            let corners = layer.canvasCorners(of: PixelRect(x: pixel.x, y: pixel.y, width: 1, height: 1))
            return CGPoint(x: (corners[0].x + corners[2].x) / 2, y: (corners[0].y + corners[2].y) / 2)
        }
        return CurveHandlesView.Handles(
            start: center(of: curve.start), end: center(of: curve.end), bends: curve.bends.map(center),
            hasSharedBend: curve.bends.count == 1 && settings.curveBends == 1)
    }

    /// The point of the unfinished curve that a click would grab.
    private func curvePoint(near point: CGPoint) -> CurvePoint? {
        guard let handles = curveHandles else { return nil }
        let reach = GuideView.reach / (zoomLevel?() ?? 1)
        var points = handles.bends.enumerated().map { (CurvePoint.bend($0.offset), $0.element) }
        points += [(.end, handles.end), (.start, handles.start)]
        return points
            .map { ($0.0, hypot($0.1.x - point.x, $0.1.y - point.y)) }
            .filter { $0.1 <= reach }
            .min { $0.1 < $1.1 }?.0
    }

    /// Redraws an unfinished curve or transform after its options have changed.
    func refreshPending() {
        switch pending {
        case .curve(let curve):
            show {
                $0.draw(
                    curve.shape(isSingle: self.settings.curveBends == 1), stroke: curve.paint,
                    width: self.settings.width)
            }
            onPendingChange?()
        case .transform(let state):
            show(state.transform)
        case .text, .adjust, nil:
            break
        }
    }

    // MARK: Free Transform

    /// The corners of what is being transformed, on the canvas.
    var transformCorners: [CGPoint]? {
        guard case .transform(let state) = pending else { return nil }
        return state.transform.corners(of: state.pixels.size)
    }

    /// Starts transforming the selection, or everything on the active layer. Returns false
    /// if there is nothing to transform, or the layer can't be changed.
    @discardableResult
    func beginTransform(named name: String = "Free Transform") -> Bool {
        if case .transform = pending { return true }
        if pending != nil { finishPending() }
        let layer = document.contents.activeLayer
        guard layer.isVisible, !layer.isLocked else { return false }
        if layer.text != nil {
            guard layer.bitmap.visibleBounds != nil else { return false }
            document.beginStep(name)
            let old = selection
            selection = nil
            pending = .transform(Transforming(
                pixels: layer.bitmap, transform: layer.transform, selection: old, isText: true))
            return true
        }

        let bitmap = layer.bitmap
        let pixels: Bitmap
        var base: Bitmap
        let area: PixelRect
        if let selection {
            guard let selected = selection.floating.map({ withoutBackground($0.pixels) })
                ?? bitmap.cropped(to: selection.region).map(withoutBackground) else { return false }
            pixels = selected
            area = selection.area
            if let floating = selection.floating {
                base = floating.base
            } else {
                base = bitmap
                base.fill(selection.region, with: .clear)
            }
        } else {
            guard let visible = bitmap.visibleBounds, let all = bitmap.cropped(to: visible) else { return false }
            pixels = all
            area = visible
            base = Bitmap(size: bitmap.size)
        }
        guard pixels.visibleBounds != nil else { return false }

        document.beginStep(name)
        preview = Preview(base: base, area: area)
        let origin = layer.origin
        let start = LayerTransform(x: Double(area.x + origin.x), y: Double(area.y + origin.y))
        let old = selection
        selection = nil
        pending = .transform(Transforming(pixels: pixels, transform: start, selection: old))
        show(start)
        return true
    }

    /// Adds an image as a new layer, and leaves it open for adjustments. Cancelling removes
    /// the layer again. An image that is larger than the canvas is scaled down to fit in the
    /// middle of it.
    func place(_ pixels: Bitmap, named name: String, centeredAt point: CGPoint, as command: String) {
        finishPending()
        selection = nil
        let canvas = document.contents.size
        let empty = Bitmap(size: canvas)
        document.beginStep(command)
        document.addLayer(Layer(name: name, content: .raster(empty)))
        preview = Preview(base: empty)
        let scale = min(
            Double(canvas.width) / Double(pixels.width), Double(canvas.height) / Double(pixels.height), 1)
        let center = scale < 1 ? CGPoint(x: Double(canvas.width) / 2, y: Double(canvas.height) / 2) : point
        var start = LayerTransform(
            x: center.x - Double(pixels.width) / 2, y: center.y - Double(pixels.height) / 2,
            scaleX: scale, scaleY: scale)
        // Whole pixels keep the image sharp.
        if scale == 1 { (start.x, start.y) = (start.x.rounded(), start.y.rounded()) }
        pending = .transform(Transforming(pixels: pixels, transform: start))
        show(start)
    }

    func flipTransform(horizontally: Bool) {
        guard case .transform(let state) = pending else { return }
        var transform = state.transform
        // Flip what is on screen, whichever way it is turned.
        if horizontally { transform.scaleX *= -1 } else { transform.scaleY *= -1 }
        transform.rotation = -transform.rotation
        show(transform)
    }

    /// Turns a quarter clockwise.
    func turnTransform() {
        guard case .transform(let state) = pending else { return }
        var transform = state.transform
        transform.rotation += .pi / 2
        show(transform)
    }

    private func show(_ transform: LayerTransform) {
        guard case .transform(var state) = pending else { return }
        var transform = transform
        if state.isText {
            // Stretched for now. The text is only drawn again at the end.
            let isMoved = transform.scaleX == 1 && transform.scaleY == 1 && transform.rotation == 0
            if isMoved { (transform.x, transform.y) = (transform.x.rounded(), transform.y.rounded()) }
            transform.resampling = isMoved ? .nearest : .smooth
            state.transform = transform
            pending = .transform(state)
            document.updateLayer(document.contents.activeLayerID) { $0.transform = transform }
            return
        }
        transform.resampling = settings.resampling
        state.transform = transform.aligned(for: state.pixels.size)
        pending = .transform(state)
        let origin = document.contents.activeLayer.origin
        show { $0.stamp(state.pixels, with: state.transform.moved(x: -Double(origin.x), y: -Double(origin.y))) }
    }

    /// Keeps the result, making the layer larger if part of it is outside.
    private func apply(_ state: Transforming) {
        let layer = document.contents.activeLayer
        if state.isText {
            let sharp = layer.covering(document.contents.size)
            document.updateLayer(layer.id) { $0 = sharp }
            document.endStep()
            return
        }
        let current = layer.canvasBounds
        let result = state.transform.box(of: state.pixels.size)
        var area = document.contents.bounds.union(result)
        if let preview, let rest = preview.base.visibleBounds {
            area = area.union(PixelRect(
                x: rest.x + current.x, y: rest.y + current.y, width: rest.width, height: rest.height))
        }
        if let preview, current.union(result) != current,
            PixelSize(width: area.width, height: area.height).isSupported {
            var pixels = Bitmap(width: area.width, height: area.height)
            pixels.stamp(preview.base, at: PixelPoint(x: current.x - area.x, y: current.y - area.y))
            pixels.stamp(state.pixels, with: state.transform.moved(x: -Double(area.x), y: -Double(area.y)))
            document.updateLayer(layer.id) {
                $0.content = .raster(pixels)
                $0.transform = LayerTransform(x: Double(area.x), y: Double(area.y))
            }
        }
        preview = nil
        document.endStep()
    }

    // MARK: Between clicks

    var hasPendingWork: Bool { pending != nil }

    /// Keeps an unfinished curve, transform or text as it is. Returns false if there is none.
    func confirmPending() -> Bool {
        switch pending {
        case .curve, .transform, .text:
            finishPending()
            return true
        case .adjust, nil:
            finishAdjusting()
            return false
        }
    }

    /// Finishes whatever is still going on, before another tool or command takes over.
    func finishPending() {
        switch pending {
        case .curve:
            pending = nil
            preview = nil
            document.endStep()
        case .transform(let state):
            pending = nil
            apply(state)
        case .text(let typing):
            // Accepts what an input method is still working on.
            typing.editor.textView.unmarkText()
            let text = typing.editor.content
            pending = nil
            apply(typing, text)
        case .adjust:
            finishAdjusting()
        case nil:
            break
        }
        // Any part that was moved off the layer is gone now.
        if let selection { self.selection = selection.clipped(to: selectionLayer.bitmap.bounds) }
    }

    /// Abandons a curve, transform or text that isn't finished. Returns false if there was none.
    @discardableResult
    func cancelPending() -> Bool {
        // What the inspector did is already finished, as far as the user knows.
        finishAdjusting()
        guard let pending else { return false }
        self.pending = nil
        preview = nil
        document.cancelStep()
        if case .transform(let state) = pending { selection = state.selection }
        return true
    }

    // MARK: Selection

    /// The active layer, as selections see it. Text is too small to hold a selection of any
    /// part of the canvas, so this has its pixels on a layer that covers the canvas.
    var selectionLayer: Layer {
        let layer = document.contents.activeLayer, canvas = document.contents.size
        guard layer.text != nil else { return layer }
        if let last = textPixels, last.canvas == canvas, last.text == layer { return last.pixels }
        var pixels = layer
        pixels.content = .raster(layer.bitmap)
        pixels = pixels.covering(canvas)
        textPixels = (layer, canvas, pixels)
        return pixels
    }

    func deselect() {
        selection = nil
    }

    func selectAll() {
        if !settings.tool.selects { settings.tool = .selection }
        finishPending()
        selection = Selection(PixelRegion(selectableArea))
    }

    /// Selects everything on the canvas that isn't selected, and the other way around.
    func invertSelection() {
        finishPending()
        selection = Selection(selection?.region.inverted(in: selectableArea))
    }

    /// Selects the connected pixels of a similar colour on the active layer.
    private func selectSimilar(from pixel: PixelPoint) {
        // Pixels outside the canvas can't be seen, so a click there selects nothing.
        let region = selectableArea.contains(pixel)
            ? selectionLayer.bitmap.floodRegion(from: pixel, tolerance: settings.selectionTolerance)
            : nil
        selection = Selection(region?.intersection(selectableArea), floodStart: pixel)
    }

    /// Selects again from the same place after the tolerance has changed.
    func refreshFloodSelection() {
        guard settings.tool == .floodSelection, let start = selection?.floodStart else { return }
        selectSimilar(from: start)
    }

    /// The part of the active layer that is on the canvas.
    private var selectableArea: PixelRect {
        let layer = selectionLayer, canvas = document.contents.size
        return PixelRect(
            x: -layer.origin.x, y: -layer.origin.y, width: canvas.width, height: canvas.height)
            .intersection(layer.bitmap.bounds)
    }

    /// Makes a layer active, and keeps the selection in the same place on the canvas.
    func activate(_ id: Layer.ID) {
        guard id != document.contents.activeLayerID else { return }
        finishPending()
        let old = selection == nil ? PixelPoint(x: 0, y: 0) : selectionLayer.origin
        document.activate(id)
        guard var selection else { return }
        let layer = selectionLayer
        selection.move(to: PixelPoint(
            x: selection.area.x + old.x - layer.origin.x, y: selection.area.y + old.y - layer.origin.y))
        self.selection = selection.clipped(to: layer.bitmap.bounds)
    }

    /// Lifts the selected pixels, leaving a transparent hole, or a copy of them.
    private func pickUpSelection(copying: Bool) {
        guard var selection else { return }
        let bitmap = document.contents.activeLayer.bitmap
        guard let pixels = selection.floating?.pixels ?? bitmap.cropped(to: selection.region) else { return }
        var base = selection.floating?.base ?? bitmap
        if copying {
            base = bitmap
        } else if selection.floating == nil {
            base.fill(selection.region, with: .clear)
        }
        selection.floating = Floating(pixels: pixels, shown: withoutBackground(pixels), base: base)
        self.selection = selection
        document.beginStep("Move Selection")
        preview = Preview(base: selection.floating!.base, area: selection.area)
    }

    private func withoutBackground(_ pixels: Bitmap) -> Bitmap {
        settings.selectionOmitsBackground ? pixels.removing(settings.background) : pixels
    }

    private func moveSelection(to corner: PixelPoint) {
        guard var selection, let floating = selection.floating else { return }
        show { $0.stamp(floating.shown, at: corner) }
        selection.move(to: corner)
        self.selection = selection
    }

    /// The selected pixels, for the clipboard.
    var selectedPixels: Bitmap? {
        guard let selection else { return nil }
        return selection.floating?.pixels ?? selectionLayer.bitmap.cropped(to: selection.region)
    }

    /// Erases the selected pixels. Returns false if there is no selection, or the layer
    /// can't be changed.
    @discardableResult
    func deleteSelection(named name: String = "Delete") -> Bool {
        let layer = document.contents.activeLayer
        guard let selection, layer.isVisible, !layer.isLocked, !layer.locksTransparency, layer.text == nil
        else { return false }
        document.beginStep(name)
        document.draw { bitmap in
            if let base = selection.floating?.base {
                bitmap.copy(selection.area, from: base)
            } else {
                bitmap.fill(selection.region, with: .clear)
            }
            return selection.area
        }
        document.endStep()
        self.selection = nil
        return true
    }

    /// Adds pixels to the active layer, and leaves them open in Free Transform. Cancelling
    /// removes them again. The canvas can grow to fit them, as part of the same undo step.
    /// Text can't hold other pixels, so they go on a new layer above it.
    @discardableResult
    func paste(_ pixels: Bitmap, at point: CGPoint, growingCanvas: Bool = false) -> Bool {
        guard document.contents.activeLayer.isVisible, !document.contents.activeLayer.isLocked else {
            return false
        }
        finishPending()
        selection = nil
        document.beginStep("Paste")
        var point = point
        if growingCanvas {
            let old = document.contents.size
            let new = PixelSize(width: max(old.width, pixels.width), height: max(old.height, pixels.height))
            if new.isSupported { document.changeImage { $0.resizeCanvas(to: new) } }
            point = .zero
        }
        if document.contents.activeLayer.text != nil {
            let name = document.contents.nextLayerName
            document.addLayer(Layer(name: name, content: .raster(Bitmap(size: document.contents.size))))
        }
        // All of that may have changed the layer, so look at it only now.
        let layer = document.contents.activeLayer
        guard let corner = layer.pixel(at: point) else {
            document.cancelStep()
            return false
        }
        preview = Preview(base: layer.bitmap)
        let start = LayerTransform(x: Double(corner.x + layer.origin.x), y: Double(corner.y + layer.origin.y))
        pending = .transform(Transforming(pixels: withoutBackground(pixels), transform: start))
        show(start)
        return true
    }
}

/// What the options bar needs to know about a canvas's tools.
@Observable
final class ToolStatus {
    fileprivate(set) var isTransforming = false
    fileprivate(set) var isTransformingText = false
    fileprivate(set) var isTyping = false
    /// The active text, if there is any.
    fileprivate(set) var text: TextInspector.Contents?
}

extension Layer {
    /// The canvas position of the layer's top-left pixel. The app's layers never have any
    /// other transform, because `ImageDocument` turns it into pixels.
    var origin: PixelPoint { PixelPoint(x: canvasBounds.x, y: canvasBounds.y) }
}

extension CGRect {
    fileprivate init(from a: CGPoint, to b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

extension TextContent.Style {
    /// Takes the font that is drawn instead of one that isn't installed.
    fileprivate mutating func replaceMissingFont() {
        guard !TextContent("", self).missingFonts.isEmpty else { return }
        fontName = (CTFontCreateWithName(fontName as CFString, fontSize, nil) as NSFont).fontName
    }
}

extension TextContent {
    /// The start of the text, as a name for its layer.
    var layerName: String {
        let line = string.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? Tool.text.name
        return line.count > 30 ? line.prefix(30).trimmingCharacters(in: .whitespaces) + "…" : line
    }
}
