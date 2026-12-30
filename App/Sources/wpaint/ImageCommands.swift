// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import PaintCore

/// The commands in the Image menu, which change every layer, and the ones that turn a
/// single layer.
extension DocumentWindowController {
    private var image: ImageDocument { layers.document }

    /// Makes a change to the whole image. The selection wouldn't fit it any more.
    /// `redrawsText` is for changes that scale or turn text.
    private func change(
        _ name: String, redrawsText: Bool = false, _ body: @escaping (inout PaintDocument) -> Void
    ) {
        canvas.tools.finishPending()
        canvas.tools.withFonts(of: redrawsText ? image.contents.layers : []) { [weak self] in
            guard let self else { return }
            canvas.tools.deselect()
            image.perform(name, body)
        }
    }

    @objc func resizeImage(_ sender: Any?) { askForSize(.image) }
    @objc func resizeCanvas(_ sender: Any?) { askForSize(.canvas) }

    private func askForSize(_ kind: ResizeDialog.Kind) {
        guard let window else { return }
        canvas.tools.finishPending()
        let model = ResizeDialog.Model(kind: kind, original: image.contents.size)
        ResizeDialog.show(model, on: window) { [weak self] in
            guard let self, model.canApply else { return }
            let background = canvas.tools.settings.background
            change(kind == .image ? "Image Size" : "Canvas Size", redrawsText: kind == .image) { model.apply(to: &$0, background: background) }
        }
    }

    @objc func cropToSelection(_ sender: Any?) {
        guard let area = canvas.selectedCanvasArea else { return NSSound.beep() }
        change("Crop") { document in _ = document.crop(to: area) }
    }

    @objc func flipImageHorizontal(_ sender: Any?) { change("Flip Horizontal", redrawsText: true) { $0.turn(.flipHorizontal) } }
    @objc func flipImageVertical(_ sender: Any?) { change("Flip Vertical", redrawsText: true) { $0.turn(.flipVertical) } }
    @objc func rotateImageRight(_ sender: Any?) { change("Rotate Right", redrawsText: true) { $0.turn(.right) } }
    @objc func rotateImageLeft(_ sender: Any?) { change("Rotate Left", redrawsText: true) { $0.turn(.left) } }

    @objc func flipLayerHorizontal(_ sender: Any?) { turnLayer("Flip Layer") { $0.flipTransform(horizontally: true) } }
    @objc func flipLayerVertical(_ sender: Any?) { turnLayer("Flip Layer") { $0.flipTransform(horizontally: false) } }
    @objc func rotateLayer(_ sender: Any?) { turnLayer("Rotate Layer") { $0.turnTransform() } }

    /// Turns the selection or the layer's contents in place, or whatever is already being
    /// transformed.
    private func turnLayer(_ name: String, _ body: @escaping (ToolController) -> Void) {
        let tools = canvas.tools
        if tools.status.isTransforming { return body(tools) }
        tools.finishPending()
        tools.withFonts(of: [image.contents.activeLayer]) {
            guard tools.beginTransform(named: name) else { return NSSound.beep() }
            body(tools)
            tools.finishPending()
        }
    }

    /// Inverts the selection, or the whole layer.
    @objc func invertColors(_ sender: Any?) {
        canvas.tools.finishPending()
        let layer = image.contents.activeLayer
        guard layer.isVisible, !layer.isLocked, layer.text == nil else { return NSSound.beep() }
        let parts = canvas.tools.selection?.region.parts ?? [layer.bitmap.bounds]
        image.perform("Invert Colors") { document in
            document.draw { bitmap in
                for part in parts { bitmap.invertColors(in: part) }
                return parts.reduce(.empty) { $0.union($1) }
            }
        }
    }

    func validateImageItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(cropToSelection): return canvas.tools.selection != nil
        case #selector(flipLayerHorizontal), #selector(flipLayerVertical), #selector(rotateLayer):
            return layers.activeRow?.isVisible == true && layers.activeRow?.isLocked == false
        case #selector(invertColors):
            return layers.activeRow?.isVisible == true && layers.activeRow?.isLocked == false
                && layers.activeRow?.isText == false
        default: return true
        }
    }
}
