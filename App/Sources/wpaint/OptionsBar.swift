// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import PaintCore
import SwiftUI

/// The colours and the chosen tool's options, across the top of each window.
struct OptionsBar: View {
    static let height: CGFloat = 38
    static let secondHeight: CGFloat = 28

    @Bindable var settings: ToolSettings
    let tools: ToolController

    private var status: ToolStatus { tools.status }

    /// The Text tool has too many options for one row. It keeps both even without any text, so
    /// that the image only moves when the tool changes.
    private var hasTwoRows: Bool { settings.tool == .text }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                row(hint: hasTwoRows ? nil : hint) { controls }
                finishing
            }
            .frame(height: Self.height)
            if hasTwoRows {
                row(hint: hint) {
                    if !status.isTransforming, let text = status.text { TextEffects(contents: text, tools: tools) }
                }
                .frame(height: Self.secondHeight)
                .padding(.bottom, 4)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { Divider() }
        .controlSize(.small)
        .font(.subheadline)  // Colour buttons don't make their labels small by themselves.
        .onChange(of: settings.width) { tools.refreshPending() }
        .onChange(of: settings.selectionTolerance) { tools.refreshFloodSelection() }
        .onChange(of: settings.curveBends) { tools.refreshPending() }
        .onChange(of: settings.resampling) { tools.refreshPending() }
    }

    /// Leaves out the hint if there is no room, and scrolls if there still isn't enough.
    private func row(hint: String?, @ViewBuilder _ controls: () -> some View) -> some View {
        let controls = controls()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                controls
                if !hasTwoRows { Spacer(minLength: 0) }
                if let hint { Text(hint).foregroundStyle(.secondary).lineLimit(1) }
                if hasTwoRows { Spacer(minLength: 0) }
            }
            HStack(spacing: 14) {
                controls
                Spacer(minLength: 0)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                // As high as the row, or the edges of text fields would be cut off.
                HStack(spacing: 14) { controls }.frame(maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private var controls: some View {
        if status.isTransforming {
            transformOptions
        } else if settings.tool == .text, let text = status.text {
            // The text has its own colour, so the ones for drawing would only confuse.
            TextInspector(contents: text, tools: tools)
        } else {
            colors
            if settings.tool.hasOptions { Divider().frame(height: 18) }
            options
        }
    }

    private var hint: String? {
        if status.isTransforming { return "Drag inside to move, outside to turn. Hold Shift to keep proportions, or turn in steps." }
        switch settings.tool {
        case .text where status.isTyping: return "Outlines, shadows and hard edges show when you finish."
        case .text where status.text == nil: return "Click to type, or drag a box for text that wraps. Click text to edit it."
        case .curve: return "Drag to draw a line, then drag once for each bend. Press Return to finish."
        default: return nil
        }
    }

    /// Stays in view however narrow the window is.
    @ViewBuilder private var finishing: some View {
        if status.isTransforming || status.isTyping {
            HStack(spacing: 6) {
                Button("Cancel") { tools.cancelPending() }
                    .help(status.isTyping ? "Leave the image as it was (Escape)" : "Put everything back (Escape)")
                Button(status.isTyping ? "Done" : "Apply") { _ = tools.confirmPending() }
                    .buttonStyle(.borderedProminent)
                    .help(status.isTyping ? "Keep the text (⌘Return)" : "Keep the result (Return)")
            }
            .fixedSize()
        }
    }

    // MARK: Free Transform

    @ViewBuilder private var transformOptions: some View {
        Text("Transform").fontWeight(.semibold).fixedSize()
        // Text is drawn again at its new size, so it has no pixels to pick from.
        if !status.isTransformingText {
            choice("Resampling", $settings.resampling, [(.smooth, "Smooth"), (.nearest, "Hard Pixels")])
        }
        HStack(spacing: 4) {
            icon("Flip Horizontal", "arrow.left.and.right") { tools.flipTransform(horizontally: true) }
            icon("Flip Vertical", "arrow.up.and.down") { tools.flipTransform(horizontally: false) }
            icon("Turn 90° Clockwise", "rotate.right") { tools.turnTransform() }
        }
    }

    private func icon(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action).labelStyle(.iconOnly).help(title)
    }

    // MARK: Tools

    private var colors: some View {
        HStack(spacing: 10) {
            ColorPicker("Color", selection: color(\.foreground))
                .accessibilityLabel("Drawing color")
            ColorPicker("Back", selection: color(\.background))
                .accessibilityLabel("Background color")
                .help("The background color. Hold Option while drawing to use it.")
            Button("Swap colors", systemImage: "arrow.left.arrow.right") { settings.swapColors() }
                .labelStyle(.iconOnly)
                .help("Swap the two colors (X)")
        }
        .fixedSize()
    }

    private func color(_ path: ReferenceWritableKeyPath<ToolSettings, Pixel>) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: settings[keyPath: path].color) },
            set: { settings[keyPath: path] = Pixel(NSColor($0)) })
    }

    @ViewBuilder private var options: some View {
        if settings.tool.usesWidth {
            slider("Width", $settings.width, in: ToolSettings.widths)
                .help("Line width ([ and ], or Option with the up and down arrows)")
        }
        if settings.tool.usesFillStyle {
            choice("Style", $settings.fillStyle, FillStyle.allCases.map { ($0, $0.rawValue) })
        }
        switch settings.tool {
        case .curve:
            choice("Bends", $settings.curveBends, [(1, "One Bend"), (2, "Two Bends")])
        case .fill:
            slider("Tolerance", $settings.tolerance, in: 0...255)
                .help("How different a color can be and still be filled")
        case .eyedropper:
            choice("Pick from", $settings.colorSource, [(.allLayers, "All Layers"), (.activeLayer, "This Layer")])
        case .selection:
            omitsBackground
        case .floodSelection:
            slider("Tolerance", $settings.selectionTolerance, in: 0...255)
                .help("How different a color can be and still be selected. Changing it adjusts the last selection.")
            omitsBackground
        default:
            EmptyView()
        }
    }

    private var omitsBackground: some View {
        Toggle("Leave out background color", isOn: $settings.selectionOmitsBackground)
            .fixedSize()
            .help("Pixels in the background color become transparent when you move or paste a selection")
    }

    private func choice<Value: Hashable>(
        _ title: String, _ value: Binding<Value>, _ choices: [(Value, String)]
    ) -> some View {
        Picker(title, selection: value) {
            ForEach(choices, id: \.0) { Text($0.1).tag($0.0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    private func slider(_ title: String, _ value: Binding<Int>, in range: ClosedRange<Int>) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Slider(
                value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                in: Double(range.lowerBound)...Double(range.upperBound))
                .frame(width: 130)
                .accessibilityLabel(title)
                .accessibilityValue("\(value.wrappedValue)")
            Text("\(value.wrappedValue)").monospacedDigit().frame(width: 26, alignment: .leading)
        }
        .fixedSize()
    }
}

extension Tool {
    /// Whether the bar has anything to show for it apart from the colours.
    fileprivate var hasOptions: Bool {
        if usesWidth || usesFillStyle { return true }
        return [.curve, .fill, .eyedropper, .selection, .floodSelection].contains(self)
    }
}
