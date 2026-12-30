// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics

/// A set of pixels of any shape, such as a selection. It is never empty.
public struct PixelRegion {
    /// The shape, measured from the region's top-left corner. Shared between copies, so
    /// that moving a complicated region is quick.
    fileprivate final class Shape {
        let size: PixelSize
        let parts: [PixelRect]
        lazy var outline = makeOutline()

        init(size: PixelSize, parts: [PixelRect]) {
            self.size = size
            self.parts = parts
        }
    }

    /// The top-left corner of `bounds`.
    public var origin: PixelPoint
    private let shape: Shape

    /// The smallest rectangle around the region.
    public var bounds: PixelRect {
        PixelRect(x: origin.x, y: origin.y, width: shape.size.width, height: shape.size.height)
    }

    /// Rectangles that make up the region without overlapping, from top to bottom.
    public var parts: [PixelRect] { shape.parts.map { $0.moved(x: origin.x, y: origin.y) } }

    /// Nil if the rectangle is empty.
    public init?(_ rect: PixelRect) { self.init(parts: [rect]) }

    /// The rectangles must not overlap. Nil if there is nothing in them.
    private init?(parts: [PixelRect]) {
        let parts = parts.filter { !$0.isEmpty }
        guard let first = parts.first else { return nil }
        let bounds = parts.reduce(first) { $0.union($1) }
        origin = PixelPoint(x: bounds.x, y: bounds.y)
        shape = Shape(
            size: PixelSize(width: bounds.width, height: bounds.height),
            parts: parts.map { $0.moved(x: -bounds.x, y: -bounds.y) })
    }

    /// The pixels in `area` whose mask is true. The mask is in rows of `width`, and starts
    /// at (0, 0). Nil if there are none.
    init?(mask: [Bool], width: Int, area: PixelRect) {
        var parts: [PixelRect] = []
        mask.withUnsafeBufferPointer { mask in
            // The parts that reach down to the previous row, from left to right.
            var open: [Int] = [], next: [Int] = []
            for y in area.y..<area.maxY {
                let row = y * width
                var x = area.x, candidate = 0
                next.removeAll(keepingCapacity: true)
                while x < area.maxX {
                    guard mask[row + x] else { x += 1; continue }
                    let start = x
                    while x < area.maxX && mask[row + x] { x += 1 }
                    // Make the part above longer if it is just as wide.
                    while candidate < open.count && parts[open[candidate]].x < start { candidate += 1 }
                    if candidate < open.count, parts[open[candidate]].x == start, parts[open[candidate]].maxX == x {
                        parts[open[candidate]].height += 1
                        next.append(open[candidate])
                    } else {
                        next.append(parts.count)
                        parts.append(PixelRect(x: start, y: y, width: x - start, height: 1))
                    }
                }
                swap(&open, &next)
            }
        }
        self.init(parts: parts)
    }

    public func contains(_ pixel: PixelPoint) -> Bool {
        let inside = PixelPoint(x: pixel.x - origin.x, y: pixel.y - origin.y)
        return shape.parts.contains { $0.contains(inside) }
    }

    /// The part inside a rectangle, or nil if there is none.
    public func intersection(_ limits: PixelRect) -> PixelRegion? {
        if limits.intersection(bounds) == bounds { return self }
        return PixelRegion(parts: parts.map { $0.intersection(limits) })
    }

    /// Everything in a rectangle that isn't in the region, or nil if all of it is.
    public func inverted(in limits: PixelRect) -> PixelRegion? {
        guard !limits.isEmpty else { return nil }
        let size = PixelSize(width: limits.width, height: limits.height)
        let inside = parts.map { $0.intersection(limits).moved(x: -limits.x, y: -limits.y) }.filter { !$0.isEmpty }
        var result = PixelRegion(
            mask: Self.mask(of: inside, size: size, value: false), width: size.width, area: PixelRect(size))
        result?.origin.x += limits.x
        result?.origin.y += limits.y
        return result
    }

    fileprivate static func mask(of parts: [PixelRect], size: PixelSize, value: Bool = true) -> [Bool] {
        var mask = [Bool](repeating: !value, count: size.width * size.height)
        mask.withUnsafeMutableBufferPointer { mask in
            for part in parts {
                for y in part.y..<part.maxY {
                    let start = y * size.width + part.x
                    mask[start..<(start + part.width)].update(repeating: value)
                }
            }
        }
        return mask
    }

    // MARK: Outline

    /// The edges around the region and its holes.
    public var outline: CGPath {
        var move = CGAffineTransform(translationX: CGFloat(origin.x), y: CGFloat(origin.y))
        return shape.outline.path.copy(using: &move) ?? shape.outline.path
    }

    /// How many corners the outline has. Animating a very large number is slow.
    public var cornerCount: Int { shape.outline.corners }
}

extension PixelRegion.Shape {
    /// Follows each edge with the region on its right-hand side.
    fileprivate func makeOutline() -> (path: CGPath, corners: Int) {
        if parts.count == 1 {
            return (CGPath(rect: CGRect(x: 0, y: 0, width: size.width, height: size.height), transform: nil), 4)
        }
        // With an empty pixel all around, nothing below has to check the limits.
        let width = size.width + 2, height = size.height + 2
        let mask = PixelRegion.mask(
            of: parts.map { $0.moved(x: 1, y: 1) }, size: PixelSize(width: width, height: height))
        var seen = [Bool](repeating: false, count: mask.count)
        let path = CGMutablePath()
        var corners = 0
        mask.withUnsafeBufferPointer { mask in
            seen.withUnsafeMutableBufferPointer { seen in
                // Right, down, left, up. A position is the corner at the top left of a pixel.
                let steps = [1, width, -1, -width]
                // From that corner, the pixels ahead on the right and left of each direction.
                let rights = [0, -1, -width - 1, -width], lefts = [-width, 0, -1, -width - 1]
                for start in width..<(mask.count - width) where mask[start] && !mask[start - width] && !seen[start] {
                    var position = start, direction = 0
                    var points: [CGPoint] = []
                    repeat {
                        if direction == 0 { seen[position] = true }
                        position += steps[direction]
                        let turn = !mask[position + rights[direction]] ? 1 : mask[position + lefts[direction]] ? 3 : 0
                        if turn != 0 {
                            points.append(CGPoint(x: position % width - 1, y: position / width - 1))
                            direction = (direction + turn) % 4
                        }
                    } while position != start || direction != 0
                    path.addLines(between: points)
                    path.closeSubpath()
                    corners += points.count
                }
            }
        }
        return (path, corners)
    }
}

extension PixelRect {
    fileprivate func moved(x dx: Int, y dy: Int) -> PixelRect {
        PixelRect(x: x + dx, y: y + dy, width: width, height: height)
    }
}

extension Bitmap {
    /// Replaces the pixels in a region, ignoring any part outside the bitmap.
    public mutating func fill(_ region: PixelRegion, with pixel: Pixel) {
        for part in region.parts { fill(part, with: pixel) }
    }

    /// The pixels in a region, as a bitmap as large as its bounds. The ones in between are
    /// transparent. Nil if part of the region is outside the bitmap.
    public func cropped(to region: PixelRegion) -> Bitmap? {
        let area = region.bounds, width = width
        guard area.intersection(bounds) == area else { return nil }
        var result = Bitmap(width: area.width, height: area.height)
        withPixels { source in
            result.withMutablePixels { target in
                for part in region.parts {
                    for y in part.y..<part.maxY {
                        let from = y * width + part.x, to = (y - area.y) * area.width + part.x - area.x
                        _ = target[to..<(to + part.width)].update(fromContentsOf: source[from..<(from + part.width)])
                    }
                }
            }
        }
        return result
    }
}
