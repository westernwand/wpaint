// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import PaintCore
import SwiftUI

/// The look of the active text layer, or of the text that is selected in its text box.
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
        VStack(alignment: .leading, spacing: 10) {
            Text("Text").font(.headline)
            Group {
                font
                Divider()
                paragraph
                Divider()
                outline
                shadow
            }
            .disabled(contents.isLocked)
        }
    }

    // MARK: Letters

    @ViewBuilder private var font: some View {
        let chosen = FontChoice(contents.style)
        Picker("Font", selection: Binding(
            get: { chosen.family }, set: { family in changeStyle("Font") { $0.setFamily(family) } })) {
            if !FontChoice.families.contains(chosen.family) { Text(chosen.family).tag(chosen.family) }
            ForEach(FontChoice.families, id: \.self) { Text($0).tag($0) }
        }
        .labelsHidden()
        .accessibilityLabel("Font")
        if !chosen.faces.isEmpty {
            Picker("Font style", selection: Binding(
                get: { contents.style.fontName }, set: { name in changeStyle("Font") { $0.fontName = name } })) {
                ForEach(chosen.faces, id: \.name) { Text($0.title).tag($0.name) }
            }
            .labelsHidden()
            .accessibilityLabel("Font style")
        }
        number("Size", contents.style.fontSize, in: 1...1000) { size in
            changeStyle("Font Size") { $0.fontSize = size }
        }
        color("Text color", contents.style.color) { color in changeStyle("Text Color") { $0.color = color } }
    }

    // MARK: Lines

    @ViewBuilder private var paragraph: some View {
        Picker("Alignment", selection: Binding(
            get: { text.alignment }, set: { alignment in change("Alignment") { $0.alignment = alignment } })) {
            Text("Automatic").tag(TextContent.Alignment.natural)
            Text("Left").tag(TextContent.Alignment.left)
            Text("Center").tag(TextContent.Alignment.center)
            Text("Right").tag(TextContent.Alignment.right)
            Text("Justified").tag(TextContent.Alignment.justified)
        }
        .help("Automatic goes by the language of the text")
        slider("Line spacing", text.lineSpacing, in: 0.5...3, step: 0.1, digits: 1) { spacing in
            change("Line Spacing") { $0.lineSpacing = spacing }
        }
        Toggle("Wrap lines", isOn: Binding(
            get: { text.boxWidth != nil }, set: { wraps in
                let width = tools.textWidth
                change("Wrap Lines") { $0.boxWidth = wraps ? width : nil }
            }))
        if let width = text.boxWidth {
            number("Box width", width, in: 1...30_000) { width in change("Box Width") { $0.boxWidth = width } }
        }
        Toggle("Smooth edges", isOn: Binding(
            get: { text.isSmooth }, set: { isSmooth in change("Smooth Edges") { $0.isSmooth = isSmooth } }))
    }

    // MARK: Outline and shadow

    @ViewBuilder private var outline: some View {
        Toggle("Outline", isOn: Binding(
            get: { text.outline != nil }, set: { isOn in
                let color = tools.settings.background
                change("Outline") { $0.outline = isOn ? .init(color: color, width: 2) : nil }
            }))
        if let outline = text.outline {
            color("Outline color", outline.color) { color in change("Outline") { $0.outline?.color = color } }
            slider("Outline width", outline.width, in: 0.5...20, step: 0.5, digits: 1) { width in
                change("Outline") { $0.outline?.width = width }
            }
        }
    }

    @ViewBuilder private var shadow: some View {
        Toggle("Shadow", isOn: Binding(
            get: { text.shadow != nil }, set: { isOn in
                change("Shadow") {
                    $0.shadow = isOn
                        ? .init(color: Pixel(red: 0, green: 0, blue: 0, alpha: 128), x: 3, y: 3, blur: 3) : nil
                }
            }))
        if let shadow = text.shadow {
            color("Shadow color", shadow.color) { color in change("Shadow") { $0.shadow?.color = color } }
            slider("Shadow right", shadow.x, in: -30...30, step: 1) { x in change("Shadow") { $0.shadow?.x = x } }
            slider("Shadow down", shadow.y, in: -30...30, step: 1) { y in change("Shadow") { $0.shadow?.y = y } }
            slider("Shadow blur", shadow.blur, in: 0...30, step: 1) { blur in
                change("Shadow") { $0.shadow?.blur = blur }
            }
        }
    }

    // MARK: Controls

    private func change(_ name: String, _ body: (inout TextContent) -> Void) { tools.changeText(name, body) }

    private func changeStyle(_ name: String, _ body: (inout TextContent.Style) -> Void) {
        tools.changeTextStyle(name, body)
    }

    private func color(_ title: String, _ value: Pixel, _ set: @escaping (Pixel) -> Void) -> some View {
        ColorPicker(title, selection: Binding(
            get: { Color(nsColor: value.color) }, set: { set(Pixel(NSColor($0))) }))
    }

    private func number(
        _ title: String, _ value: Double, in range: ClosedRange<Double>, _ set: @escaping (Double) -> Void
    ) -> some View {
        let binding = Binding(
            get: { value }, set: { set(min(max($0, range.lowerBound), range.upperBound)) })
        return HStack(spacing: 4) {
            Text(title)
            TextField(title, value: binding, format: .number.precision(.fractionLength(0...1)).grouping(.never))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .onSubmit { tools.onTextOptionEntered?() }
            Stepper(title, value: binding, in: range).labelsHidden()
        }
    }

    private func slider(
        _ title: String, _ value: Double, in range: ClosedRange<Double>, step: Double, digits: Int = 0,
        _ set: @escaping (Double) -> Void
    ) -> some View {
        let shown = value.formatted(.number.precision(.fractionLength(digits)))
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(title): \(shown)")
            // Rounds by itself, because a slider with steps shows a mark for each.
            Slider(
                value: Binding(
                    get: { min(max(value, range.lowerBound), range.upperBound) },
                    set: { set(($0 / step).rounded() * step) }),
                in: range)
                .accessibilityLabel(title)
                .accessibilityValue(shown)
        }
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
