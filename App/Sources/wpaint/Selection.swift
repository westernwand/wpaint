// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import PaintCore

extension ToolController {
    /// The selected pixels of a layer.
    struct Selection {
        /// In the layer's own pixels.
        private(set) var region: PixelRegion
        /// The pixels that have been picked up, once the selection has been moved or
        /// pasted. The document always shows them in place. Keeping them here means that
        /// moving again uncovers what is underneath.
        var floating: Floating?
        /// Where the Flood Selection tool was clicked, until the selection is changed in any
        /// other way. Its tolerance can still be adjusted.
        private(set) var floodStart: PixelPoint?

        /// The smallest rectangle around the selection.
        var area: PixelRect { region.bounds }

        /// Nil if there is nothing to select.
        init?(_ region: PixelRegion?, floating: Floating? = nil, floodStart: PixelPoint? = nil) {
            guard let region else { return nil }
            self.region = region
            self.floating = floating
            self.floodStart = floodStart
        }

        mutating func move(to corner: PixelPoint) {
            region.origin = corner
            floodStart = nil
        }

        /// The part inside a rectangle, without any picked up pixels. Nil if there is none.
        func clipped(to limits: PixelRect) -> Selection? { Selection(region.intersection(limits)) }
    }

    struct Floating {
        var pixels: Bitmap
        /// The pixels to show, which may leave out the background colour.
        var shown: Bitmap
        /// The layer without those pixels.
        var base: Bitmap
    }
}
