// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import PaintCore
import SwiftUI

/// The look of the active text layer, or of the text that is selected in its text box.
/// Part of `OptionsBar`. Its other settings are in `TextEffects`.
struct TextInspector: View {
    /// What the inspector shows.
    struct Contents: Equatable {
        /// Everything about the text except its words.
        var text: TextContent
        /// The style of the first letter that a change would affect.
        var style: TextContent.Style
        var isLocked: Bool
    }

    let contents: Contents
    let tools: ToolController

    private var text: TextContent { contents.text }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                ColorPicker("Color", selection: Binding(
                    get: { Color(nsColor: contents.style.color.color) },
                    set: { color in tools.changeTextStyle("Text Color") { $0.color = Pixel(NSColor(color)) } }))
                    .accessibilityLabel("Text color")
                    .fixedSize()
                font
                NumberField(title: "Size", value: contents.style.fontSize, range: 1...1000, width: 44, tools: tools) { size in
                    tools.changeTextStyle("Font Size") { $0.fontSize = size }
                }
                alignment
                NumberField(
                    title: "Line spacing", label: "Spacing", value: text.lineSpacing, range: 0.5...3, step: 0.1,
                    width: 34, tools: tools) { spacing in
                    tools.changeText("Line Spacing") { $0.lineSpacing = spacing }
                }
            }
            .disabled(contents.isLocked)
        }
    }

    @ViewBuilder private var font: some View {
        let chosen = FontChoice(contents.style)
        // Fixed widths, so that nothing moves while fonts are tried out.
        FontButton(family: chosen.family, tools: tools).frame(width: 130, height: 20)
        Picker("Font style", selection: Binding(
            get: { contents.style.fontName },
            set: { name in tools.changeTextStyle("Font") { $0.fontName = name } })) {
            ForEach(chosen.faces, id: \.name) { Text($0.title).tag($0.name) }
        }
        .labelsHidden()
        .frame(width: 100)
        .disabled(chosen.faces.isEmpty)
    }

    private var alignment: some View {
        Picker("Alignment", selection: Binding(
            get: { text.alignment },
            set: { alignment in tools.changeText("Alignment") { $0.alignment = alignment } })) {
            Text("Automatic").tag(TextContent.Alignment.natural)
            Text("Left").tag(TextContent.Alignment.left)
            Text("Center").tag(TextContent.Alignment.center)
            Text("Right").tag(TextContent.Alignment.right)
            Text("Justified").tag(TextContent.Alignment.justified)
        }
        .labelsHidden()
        .frame(width: 100)
        .help("Alignment. Automatic goes by the language of the text.")
    }
}

/// The text's other settings, in the bar's second row.
struct TextEffects: View {
    let contents: TextInspector.Contents
    let tools: ToolController

    private var text: TextContent { contents.text }

    var body: some View {
        HStack(spacing: 10) {
            paragraph
            Divider().frame(height: 18)
            outline
            Divider().frame(height: 18)
            shadow
        }
        .disabled(contents.isLocked)
    }

    @ViewBuilder private var paragraph: some View {
        toggle("Wrap lines", text.boxWidth != nil) { wraps in
            let width = tools.textWidth
            change("Wrap Lines") { $0.boxWidth = wraps ? width : nil }
        }
        if let width = text.boxWidth {
            number("Box width", label: "", width, in: 1...30_000) { width in
                change("Box Width") { $0.boxWidth = width }
            }
        }
        toggle("Smooth edges", text.isSmooth) { isSmooth in change("Smooth Edges") { $0.isSmooth = isSmooth } }
    }

    @ViewBuilder private var outline: some View {
        toggle("Outline", text.outline != nil) { isOn in
            let color = tools.settings.background
            change("Outline") { $0.outline = isOn ? .init(color: color, width: 2) : nil }
        }
        if let outline = text.outline {
            color("Outline color", outline.color) { color in change("Outline") { $0.outline?.color = color } }
            number("Outline width", label: "", outline.width, in: 0.5...20, step: 0.5) { width in
                change("Outline") { $0.outline?.width = width }
            }
        }
    }

    @ViewBuilder private var shadow: some View {
        toggle("Shadow", text.shadow != nil) { isOn in
            change("Shadow") {
                $0.shadow = isOn
                    ? .init(color: Pixel(red: 0, green: 0, blue: 0, alpha: 128), x: 3, y: 3, blur: 3) : nil
            }
        }
        if let shadow = text.shadow {
            color("Shadow color", shadow.color) { color in change("Shadow") { $0.shadow?.color = color } }
            number("Shadow right", label: "X", shadow.x, in: -30...30) { x in change("Shadow") { $0.shadow?.x = x } }
            number("Shadow down", label: "Y", shadow.y, in: -30...30) { y in change("Shadow") { $0.shadow?.y = y } }
            number("Shadow blur", label: "Blur", shadow.blur, in: 0...30) { blur in
                change("Shadow") { $0.shadow?.blur = blur }
            }
        }
    }

    // MARK: Controls

    private func change(_ name: String, _ body: (inout TextContent) -> Void) { tools.changeText(name, body) }

    private func toggle(_ title: String, _ value: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { value }, set: { set($0) })).fixedSize()
    }

    private func color(_ title: String, _ value: Pixel, _ set: @escaping (Pixel) -> Void) -> some View {
        ColorPicker(title, selection: Binding(
            get: { Color(nsColor: value.color) }, set: { set(Pixel(NSColor($0))) }))
            .labelsHidden()
            .help(title)
    }

    private func number(
        _ title: String, label: String? = nil, _ value: Double, in range: ClosedRange<Double>, step: Double = 1,
        _ set: @escaping (Double) -> Void
    ) -> some View {
        NumberField(title: title, label: label, value: value, range: range, step: step, width: 38, tools: tools, set: set)
    }
}

/// A number to type, or to change in steps.
private struct NumberField: View {
    let title: String
    /// What is shown instead of the title, if it's too long.
    var label: String?
    let value: Double
    let range: ClosedRange<Double>
    var step = 1.0
    var width: CGFloat = 50
    let tools: ToolController
    let set: (Double) -> Void

    var body: some View {
        let binding = Binding(
            get: { value }, set: { set(min(max($0, range.lowerBound), range.upperBound)) })
        HStack(spacing: 4) {
            if label != "" { Text(label ?? title).fixedSize() }
            TextField(title, value: binding, format: .number.precision(.fractionLength(0...1)).grouping(.never))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: width)
                .onSubmit { tools.onTextOptionEntered?() }
            Stepper(title, value: binding, in: range, step: step).labelsHidden()
        }
        .help(title)
    }
}

/// A font as people choose it: a family, and one of its styles.
struct FontChoice {
    struct Face {
        var name: String
        var title: String
    }

    static let families = NSFontManager.shared.availableFontFamilies

    /// The font's own name if this Mac doesn't have it.
    let family: String
    let faces: [Face]

    init(_ style: TextContent.Style) {
        guard let family = NSFont(name: style.fontName, size: 12)?.familyName else {
            family = style.fontName
            faces = []
            return
        }
        self.family = family
        let members = NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []
        let faces = members.compactMap { member -> Face? in
            guard let name = member[0] as? String, let title = member[1] as? String else { return nil }
            return Face(name: name, title: title)
        }
        self.faces = faces.contains { $0.name == style.fontName } ? faces : []
    }
}

extension TextContent.Style {
    /// Changes the font, and stays bold or italic if the new one can be.
    mutating func setFamily(_ family: String) {
        let manager = NSFontManager.shared
        if let font = NSFont(name: fontName, size: 12) {
            let converted = manager.convert(font, toFamily: family)
            if converted.familyName == family {
                fontName = converted.fontName
                return
            }
        }
        if let name = manager.availableMembers(ofFontFamily: family)?.first?[0] as? String { fontName = name }
    }
}
