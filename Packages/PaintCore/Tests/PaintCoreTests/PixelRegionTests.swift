// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Testing
@testable import PaintCore

/// A region of random pixels, with corners that touch, holes and separate pieces.
private func noise(_ size: PixelSize, seed: UInt64) -> (region: PixelRegion, mask: [Bool]) {
    var generator = SeededGenerator(state: seed)
    let mask = (0..<(size.width * size.height)).map { _ in Int.random(in: 0..<5, using: &generator) < 3 }
    return (PixelRegion(mask: mask, width: size.width, area: PixelRect(size))!, mask)
}

@Test(arguments: 1...5)
func regionsMatchTheirMask(seed: UInt64) {
    let size = PixelSize(width: 13, height: 9), all = PixelRect(size)
    let (region, mask) = noise(size, seed: seed)
    let limits = PixelRect(x: 3, y: 2, width: 20, height: 4)
    let clipped = region.intersection(limits), inverted = region.inverted(in: all)
    let outside = region.inverted(in: limits)
    let outline = region.outline
    for y in 0..<size.height {
        for x in 0..<size.width {
            let point = PixelPoint(x: x, y: y), isIn = mask[y * size.width + x]
            #expect(region.contains(point) == isIn)
            #expect(region.parts.count { $0.contains(point) } == (isIn ? 1 : 0))
            #expect(inverted?.contains(point) == !isIn)
            #expect(clipped?.contains(point) == (isIn && limits.contains(point)))
            #expect(outside?.contains(point) == (!isIn && limits.contains(point)))
            // The holes go the other way around, so both rules agree.
            let center = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
            #expect(outline.contains(center, using: .evenOdd) == isIn && outline.contains(center) == isIn)
        }
    }
    #expect(outside?.contains(PixelPoint(x: 20, y: 3)) == true)
    #expect(inverted?.inverted(in: all)?.parts == region.parts)
}

@Test func rectanglesStayWhole() throws {
    let rect = PixelRect(x: 4, y: 3, width: 5, height: 2), all = PixelRect(x: 0, y: 0, width: 20, height: 10)
    var region = try #require(PixelRegion(rect))
    #expect(region.inverted(in: all)?.inverted(in: all)?.parts == [rect] && region.cornerCount == 4)
    #expect(region.inverted(in: all)?.cornerCount == 8, "the hole and the edge")
    #expect(region.inverted(in: rect) == nil && region.intersection(PixelRect(x: 9, y: 3, width: 2, height: 2)) == nil)
    region.origin = PixelPoint(x: -2, y: 1)
    #expect(region.bounds == PixelRect(x: -2, y: 1, width: 5, height: 2) && region.outline.boundingBox.minX == -2)
    #expect(PixelRegion(.empty) == nil)
}

@Test(arguments: [0, 40, 255])
func floodRegionsMatchFills(tolerance: Int) throws {
    let size = PixelSize(width: 30, height: 20), start = PixelPoint(x: 15, y: 10)
    var generator = SeededGenerator(state: 7)
    var bitmap = Bitmap(size: size)
    for y in 0..<size.height {
        for x in 0..<size.width {
            bitmap[x, y] = Pixel(red: UInt8.random(in: 0..<2, using: &generator) * 60, green: 0, blue: 0)
        }
    }
    let region = try #require(bitmap.floodRegion(from: start, tolerance: tolerance))
    let marker = Pixel(red: 0, green: 255, blue: 0)
    var filled = bitmap, other = bitmap
    #expect(filled.floodFill(from: start, with: .color(marker), tolerance: tolerance) == region.bounds)
    other.fill(region, with: marker)
    #expect(filled == other)
    let copied = try #require(filled.cropped(to: region))
    #expect(copied.size == PixelSize(width: region.bounds.width, height: region.bounds.height))
    for y in 0..<copied.height {
        for x in 0..<copied.width { #expect(copied[x, y] == marker || copied[x, y] == .clear) }
    }
    #expect(bitmap.floodRegion(from: PixelPoint(x: 30, y: 0)) == nil)
}
