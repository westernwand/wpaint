// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import Testing
@testable import PaintCore

private let size = PixelSize(width: 120, height: 80)

/// Text that uses everything there is.
private func fancyText() -> TextContent {
    var first = TextContent.Style(fontName: "Times-Roman", fontSize: 21.5, color: Pixel(red: 200, green: 7, blue: 0))
    first.isUnderlined = true
    first.kerning = 1.25
    var second = TextContent.Style(fontSize: 14, color: Pixel(red: 10, green: 90, blue: 250, alpha: 77))
    second.ligatures = 0
    second.baselineOffset = -3
    var text = TextContent(
        runs: [.init("“Quotes” & 日本\n", first), .init("🎨 two", second)],
        orientation: CGAffineTransform(rotationAngle: 0.3).scaledBy(x: -1.5, y: 0.7))
    text.alignment = .center
    text.lineSpacing = 1.3
    text.boxWidth = 90
    text.isSmooth = false
    text.outline = .init(color: .white, width: 1.5)
    text.shadow = .init(color: Pixel(red: 0, green: 0, blue: 0, alpha: 128), x: 2, y: -3, blur: 4)
    return text
}

private func document(_ text: TextContent) -> PaintDocument {
    PaintDocument(size: size, layers: [
        Layer(name: "Background", content: .raster(Bitmap(size: size, fill: .white))),
        Layer(name: "Text", text: text, at: PixelPoint(x: 60, y: 20)),
    ])!
}

private func json(_ package: FileWrapper) throws -> [String: Any] {
    let data = try #require(package.fileWrappers?["document.json"]?.regularFileContents)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

/// Changes the saved text layer.
private func edit(_ package: FileWrapper, _ change: (inout [String: Any]) -> Void) throws {
    var contents = try json(package)
    var layers = try #require(contents["layers"] as? [[String: Any]])
    change(&layers[1])
    contents["layers"] = layers
    package.removeFileWrapper(package.fileWrappers!["document.json"]!)
    package.addRegularFile(
        withContents: try JSONSerialization.data(withJSONObject: contents), preferredFilename: "document.json")
}

@Test(arguments: [fancyText(), TextContent("Plain"), TextContent("")])
func textLayersRoundTripExactly(_ text: TextContent) throws {
    let doc = document(text)
    let read = try ProjectFile().read(ProjectFile().write(doc))
    #expect(read == doc)
    #expect(read.activeLayer.text == text)
    #expect(read.activeLayer.textCorners == doc.activeLayer.textCorners)
}

@Test func onlyProjectsWithTextNeedTheNewFormat() throws {
    var doc = document(TextContent("Hi"))
    #expect(try json(ProjectFile().write(doc))["formatVersion"] as? Int == 2)
    doc.rasterize(doc.activeLayerID)
    #expect(try json(ProjectFile().write(doc))["formatVersion"] as? Int == 1, "wpaint 0.2 can open it")
}

@Test func textWithAMissingFontLooksAsItWasSaved() throws {
    let doc = document(TextContent("Hello", .init(fontSize: 30)))
    let package = try ProjectFile().write(doc)
    try edit(package) { layer in
        var text = layer["text"] as! [String: Any]
        var runs = text["runs"] as! [[String: Any]]
        runs[0]["font"] = "NoSuchFont-Bold"
        text["runs"] = runs
        layer["text"] = text
    }
    var read = try ProjectFile().read(package)
    #expect(Compositor.flatten(read) == Compositor.flatten(doc))
    #expect(read.activeLayer.text?.missingFonts == ["NoSuchFont-Bold"])
    #expect(doc.activeLayer.text?.missingFonts == [])
    // Saving again keeps the name, and neither moving nor cropping draws the text again.
    #expect(try ProjectFile().read(ProjectFile().write(read)) == read)
    read.crop(to: PixelRect(x: 10, y: 10, width: 100, height: 60))
    #expect(read.activeLayer.bitmap == doc.activeLayer.bitmap)
    #expect(read.activeLayer.textPosition == PixelPoint(x: 50, y: 10))
}

@Test func savingAgainReusesUnchangedText() throws {
    let file = ProjectFile()
    var doc = document(TextContent("Hi"))
    let name = "\(doc.activeLayerID.uuidString).png"
    func image(_ package: FileWrapper) -> FileWrapper? { package.fileWrappers?["layers"]?.fileWrappers?[name] }
    let first = image(try file.write(doc))
    doc.update(doc.activeLayerID) { $0.transformText(by: CGAffineTransform(translationX: 5, y: 5)) }
    let second = image(try file.write(doc))
    #expect(first != nil && second === first)
    doc.update(doc.activeLayerID) { $0.setText(TextContent("Changed")) }
    let third = image(try file.write(doc))
    #expect(third != nil && third !== first)
}

@Test func damagedTextIsRefusedOrRepaired() throws {
    let damaged = FileError.damaged("the layer “Text”")
    let withoutText = try ProjectFile().write(document(TextContent("Hi")))
    try edit(withoutText) { $0["text"] = nil }
    #expect(throws: damaged) { try ProjectFile().read(withoutText) }

    let wrongKind = try ProjectFile().write(document(TextContent("Hi")))
    try edit(wrongKind) { $0["kind"] = "raster" }
    #expect(throws: damaged) { try ProjectFile().read(wrongKind) }

    // Impossible values have to survive being opened, edited and transformed.
    let strange = try ProjectFile().write(document(fancyText()))
    try edit(strange) { layer in
        var text = layer["text"] as! [String: Any]
        text["runs"] = [["text": "Hi", "font": "", "size": -1e300, "color": "#12é", "kerning": 1e300, "ligatures": -9]]
        text["orientation"] = [0, 0, 0, 0]
        text["alignment"] = "sideways"
        text["boxWidth"] = -5
        text["lineSpacing"] = 1e300
        text["originX"] = Int.min
        text["originY"] = Int.max
        text["shadow"] = ["color": "", "x": 1e300, "y": -1e300, "blur": 1e300]
        text["outline"] = ["color": "#ffffffffffffffff", "width": 1e300]
        layer["text"] = text
    }
    var read = try ProjectFile().read(strange)
    read.update(read.activeLayerID) { layer in
        layer.transformText(by: CGAffineTransform(scaleX: 2, y: 2))
        if var text = layer.text {
            text.runs[0].text = "Other"
            layer.setText(text)
        }
    }
    #expect(read.activeLayer.text?.string == "Other" && read.activeLayer.bitmap.size.isSupported)
    _ = try ProjectFile().write(read)
}

@Test func openRasterKeepsHowTextLooks() throws {
    let doc = document(fancyText())
    let imported = try OpenRasterFile.read(OpenRasterFile.write(doc)).document
    #expect(imported.activeLayer.text == nil)
    #expect(imported.activeLayer.name == "Text")
    #expect(Compositor.flatten(imported) == Compositor.flatten(doc))
}
