// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import PaintCore
import SwiftUI

final class DocumentWindowController: NSWindowController, NSToolbarDelegate, NSMenuItemValidation {
    let canvas: CanvasView
    let scrollView: CanvasScrollView
    let layers: LayersModel
    private let layersPanel: NSView

    init(document: ImageDocument, settings: ToolSettings = .shared) {
        canvas = CanvasView(document: document, settings: settings)
        scrollView = CanvasScrollView(canvas: canvas)
        layers = LayersModel(document: document, tools: canvas.tools)
        // These buttons use the window's own commands, which exist only later.
        weak var controller: DocumentWindowController?
        let layersPanel = NSHostingView(rootView: LayersPanel(
            model: layers, addFromFile: { controller?.addLayerFromFile(nil) },
            addFromClipboard: { controller?.pasteAsNewLayer(nil) }))
        layersPanel.sizingOptions = []
        self.layersPanel = layersPanel

        // Fit the image, but stay well inside the screen.
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1280, height: 800)
        let image = canvas.frame.size
        let size = NSSize(
            width: min(
                max(image.width + 40 + ToolPalette.width, 704) + LayersPanel.width,
                screen.width * 0.85),
            height: min(max(image.height + 40, 500) + OptionsBar.height, screen.height * 0.8))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        let palette = NSHostingView(rootView: ToolPalette(settings: settings))
        palette.sizingOptions = []
        let bar = NSHostingView(rootView: OptionsBar(settings: settings, tools: canvas.tools))
        // It decides its own height, but never the window's width.
        bar.sizingOptions = .intrinsicContentSize
        bar.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        bar.setContentHuggingPriority(.init(1), for: .horizontal)
        bar.setContentHuggingPriority(.required, for: .vertical)
        // A stack view closes the gap when the layers panel is hidden.
        let main = NSStackView(views: [palette, scrollView, layersPanel])
        main.spacing = 0
        main.distribution = .fill
        let content = NSView()
        for part in [main, bar] {
            part.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(part)
        }
        scrollView.setContentHuggingPriority(.init(1), for: .horizontal)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: content.topAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            main.topAnchor.constraint(equalTo: bar.bottomAnchor),
            main.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            main.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            main.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            layersPanel.topAnchor.constraint(equalTo: main.topAnchor),
            layersPanel.bottomAnchor.constraint(equalTo: main.bottomAnchor),
            layersPanel.widthAnchor.constraint(equalToConstant: LayersPanel.width),
            palette.topAnchor.constraint(equalTo: main.topAnchor),
            palette.bottomAnchor.constraint(equalTo: main.bottomAnchor),
            palette.widthAnchor.constraint(equalToConstant: ToolPalette.width),
            scrollView.topAnchor.constraint(equalTo: main.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: main.bottomAnchor),
        ])
        window.contentView = content
        window.contentMinSize = NSSize(width: 700, height: 440)
        window.tabbingMode = .automatic
        // The same colours as the image. Drawing in the screen's own, deeper format is much
        // slower, and has nothing to add.
        window.colorSpace = .sRGB
        window.depthLimit = .twentyfourBitRGB
        super.init(window: window)
        controller = self

        let toolbar = NSToolbar(identifier: "Document")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.layoutIfNeeded()
        window.center()
        window.initialFirstResponder = canvas
        shouldCascadeWindows = true

        if image.width > scrollView.contentSize.width || image.height > scrollView.contentSize.height {
            scrollView.zoomToFit(nil)
        }
        scrollView.onZoom = { [weak self] in self?.showZoom($0) }
        canvas.onResize = { [weak self] in
            guard let self else { return }
            scrollView.canvasResized()
            showZoom(scrollView.magnification)
        }
        showZoom(scrollView.magnification)
        layers.isShown = true
        layers.onActivate = { [weak self] in self?.focusCanvas() }
    }

    private func focusCanvas() { window?.makeFirstResponder(canvas.tools.textEditor?.textView ?? canvas) }

    var showsLayersPanel: Bool {
        get { !layersPanel.isHidden }
        set {
            layersPanel.isHidden = !newValue
            layers.isShown = newValue
        }
    }

    @objc func toggleLayersPanel(_ sender: Any?) {
        showsLayersPanel.toggle()
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    private func showZoom(_ zoom: CGFloat) {
        window?.subtitle = "\(Int(canvas.frame.width)) × \(Int(canvas.frame.height)), \(Int((zoom * 100).rounded()))%"
    }

    // MARK: Menu commands

    @objc func zoomIn(_ sender: Any?) { scrollView.zoomIn(sender) }
    @objc func zoomOut(_ sender: Any?) { scrollView.zoomOut(sender) }
    @objc func zoomToActualSize(_ sender: Any?) { scrollView.zoomToActualSize(sender) }
    @objc func zoomToFit(_ sender: Any?) { scrollView.zoomToFit(sender) }
    @objc func toggleGrid(_ sender: Any?) { GridSettings.shared.isShown.toggle() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(zoomIn): return scrollView.magnification < scrollView.maxMagnification
        case #selector(zoomOut): return scrollView.magnification > scrollView.minMagnification
        case #selector(toggleGrid):
            item.state = GridSettings.shared.isShown ? .on : .off
            return true
        case #selector(toggleLayersPanel):
            item.title = showsLayersPanel ? "Hide Layers" : "Show Layers"
            return true
        default: return validateLayerItem(item)
        }
    }

    // MARK: Toolbar

    private static let zoomItem = NSToolbarItem.Identifier("Zoom")
    private static let layersItem = NSToolbarItem.Identifier("Layers")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.zoomItem, Self.layersItem] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.zoomItem, Self.layersItem] }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        if identifier == Self.layersItem {
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.image = NSImage(systemSymbolName: "square.3.layers.3d", accessibilityDescription: "Layers")
            item.label = "Layers"
            item.toolTip = "Show or hide the layers"
            item.isBordered = true
            item.target = self
            item.action = #selector(toggleLayersPanel)
            return item
        }
        guard identifier == Self.zoomItem else { return nil }
        let names = ["Zoom Out", "Zoom to Fit", "Zoom In"]
        let symbols = ["minus.magnifyingglass", "arrow.up.left.and.down.right.magnifyingglass", "plus.magnifyingglass"]
        let group = NSToolbarItemGroup(
            itemIdentifier: identifier,
            images: zip(symbols, names).map { NSImage(systemSymbolName: $0, accessibilityDescription: $1)! },
            selectionMode: .momentary, labels: names, target: self, action: #selector(changeZoom))
        for (item, name) in zip(group.subitems, names) { item.toolTip = name }
        group.label = "Zoom"
        return group
    }

    @objc private func changeZoom(_ sender: NSToolbarItemGroup) {
        switch sender.selectedIndex {
        case 0: zoomOut(sender)
        case 1: zoomToFit(sender)
        default: zoomIn(sender)
        }
    }
}
