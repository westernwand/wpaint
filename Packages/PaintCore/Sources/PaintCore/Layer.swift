// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What a layer holds.
public enum LayerContent: Equatable, Sendable {
    case raster(Bitmap)
    /// Text that can be edited. Tools can't draw on it.
    case text(RenderedText)
}

/// One layer of a document.
public struct Layer: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var content: LayerContent
    public var transform: LayerTransform
    public var blendMode: BlendMode
    public var isVisible: Bool
    /// Tools and commands must leave a locked layer alone. The model only records this.
    public var isLocked: Bool
    /// Tools only paint where the layer already has something, and can't erase it. The
    /// model only records this too.
    public var locksTransparency: Bool

    /// From 0 (invisible) to 1. Values outside that range are limited to it.
    public var opacity: Double {
        didSet { opacity = Self.limitedOpacity(opacity) }
    }

    public init(
        id: UUID = UUID(),
        name: String,
        content: LayerContent,
        transform: LayerTransform = .identity,
        opacity: Double = 1,
        blendMode: BlendMode = .normal,
        isVisible: Bool = true,
        isLocked: Bool = false,
        locksTransparency: Bool = false
    ) {
        self.id = id
        self.name = name
        self.content = content
        self.transform = transform
        self.opacity = Self.limitedOpacity(opacity)
        self.blendMode = blendMode
        self.isVisible = isVisible
        self.isLocked = isLocked
        self.locksTransparency = locksTransparency
    }

    /// The layer as pixels, before its transform is applied.
    public var bitmap: Bitmap {
        switch content {
        case .raster(let bitmap): bitmap
        case .text(let rendered): rendered.bitmap
        }
    }

    /// Changes the layer's pixels in place. Text layers stay as they are, because their
    /// pixels only come from their text.
    ///
    /// Reading `bitmap`, changing it and storing it back would copy the whole layer
    /// every time, which is too slow for drawing.
    public mutating func modifyBitmap(_ change: (inout Bitmap) -> Void) {
        switch content {
        case .raster(var bitmap):
            content = Self.placeholder  // So that `bitmap` is the only reference.
            change(&bitmap)
            content = .raster(bitmap)
        case .text: break
        }
    }

    /// A tiny stand-in for content that is stored elsewhere.
    static let placeholder = LayerContent.raster(Bitmap(width: 1, height: 1))

    /// The canvas area this layer can touch. Redraw it when the layer changes.
    public var canvasBounds: PixelRect {
        transform.canvasBounds(of: bitmap.size)
    }

    /// The layer pixel under a canvas position, which may be outside the layer.
    /// Returns nil if the layer is squashed to nothing.
    public func pixel(at canvasPoint: CGPoint) -> PixelPoint? {
        transform.layerPixel(at: canvasPoint, size: bitmap.size)
    }

    /// Where the corners of part of the layer are on the canvas, going around it.
    /// `area` is in the layer's own pixels.
    public func canvasCorners(of area: PixelRect) -> [CGPoint] {
        [(area.x, area.y), (area.maxX, area.y), (area.maxX, area.maxY), (area.x, area.maxY)].map {
            transform.canvasPoint(at: CGPoint(x: $0.0, y: $0.1), size: bitmap.size)
        }
    }

    /// A copy with its own identity.
    public func duplicated(name: String) -> Layer {
        Layer(
            name: name, content: content, transform: transform, opacity: opacity,
            blendMode: blendMode, isVisible: isVisible, isLocked: isLocked,
            locksTransparency: locksTransparency)
    }

    private static func limitedOpacity(_ value: Double) -> Double {
        value.isNaN ? 1 : min(max(value, 0), 1)
    }
}
