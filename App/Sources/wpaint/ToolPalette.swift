// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import PaintCore
import SwiftUI

/// The tools, colours and options at the side of each window.
struct ToolPalette: View {
    static let width: CGFloat = 180

    @Bindable var settings: ToolSettings
    let tools: ToolController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 1) {
                    ForEach(Tool.allCases) { toolButton($0) }
                }
                Divider()
                colors
                if tools.status.isTransforming {
                    Divider()
                    transformOptions
                } else {
                    options
                    if let text = tools.status.text {
                        Divider()
                        TextInspector(contents: text, tools: tools)
                    }
                }
            }
            .padding(10)
        }
        .frame(width: Self.width)
        .controlSize(.small)
        .onChange(of: settings.width) { tools.refreshPending() }
        .onChange(of: settings.selectionTolerance) { tools.refreshFloodSelection() }
        .onChange(of: settings.curveBends) { tools.refreshPending() }
        .onChange(of: settings.resampling) { tools.refreshPending() }
    }

    private var textOptions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if tools.status.isTyping {
                HStack {
                    Button("Done") { _ = tools.confirmPending() }
                        .buttonStyle(.borderedProminent)
                        .help("Keep the text (⌘Return)")
                    Button("Cancel") { tools.cancelPending() }
                        .help("Leave the image as it was (Escape)")
                }
            }
            Text(tools.status.isTyping
                ? "Click outside the text to finish. Its outline, shadow and hard edges only show then."
                : "Click to type, or drag a box for text that wraps. Click text to edit it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var transformOptions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Transform").font(.headline)
            // Text is drawn again at its new size, so it has no pixels to pick from.
            if !tools.status.isTransformingText {
                Picker("Resampling", selection: $settings.resampling) {
                    Text("Smooth").tag(Resampling.smooth)
                    Text("Hard Pixels").tag(Resampling.nearest)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            HStack(spacing: 4) {
                icon("Flip Horizontal", "arrow.left.and.right") { tools.flipTransform(horizontally: true) }
                icon("Flip Vertical", "arrow.up.and.down") { tools.flipTransform(horizontally: false) }
                icon("Turn 90° Clockwise", "rotate.right") { tools.turnTransform() }
            }
            Button("Apply") { _ = tools.confirmPending() }
                .buttonStyle(.borderedProminent)
                .help("Keep the result (Return)")
            Button("Cancel") { tools.cancelPending() }
                .help("Put everything back (Escape)")
            Text("Drag inside to move, outside to turn. Hold Shift to keep proportions, or turn in steps.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func icon(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action).labelStyle(.iconOnly).help(title)
    }

    private func toolButton(_ tool: Tool) -> some View {
        let isChosen = settings.tool == tool
        return Button {
            settings.tool = tool
        } label: {
            HStack(spacing: 6) {
                Image(nsImage: tool.icon)
                    .font(.system(size: 14))
                    .frame(width: 22)
                Text(tool.name)
                    .font(.system(size: 12))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .frame(height: 24)
            .foregroundStyle(isChosen ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("\(tool.name) (\(tool.key.uppercased()))")
        .accessibilityLabel(tool.name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var colors: some View {
        VStack(alignment: .leading, spacing: 6) {
            ColorPicker("Color", selection: color(\.foreground))
                .accessibilityLabel("Drawing color")
            ColorPicker("Back", selection: color(\.background))
                .accessibilityLabel("Background color")
            Button("Swap", systemImage: "arrow.up.arrow.down") { settings.swapColors() }
                .accessibilityLabel("Swap colors")
                .help("Swap the two colors (X). Hold Option while drawing to use the background color.")
        }
    }

    private func color(_ path: ReferenceWritableKeyPath<ToolSettings, Pixel>) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: settings[keyPath: path].color) },
            set: { settings[keyPath: path] = Pixel(NSColor($0)) })
    }

    @ViewBuilder private var options: some View {
        if settings.tool.usesWidth {
            VStack(alignment: .leading, spacing: 2) {
                Text("Width: \(settings.width)")
                Slider(
                    value: Binding(get: { Double(settings.width) }, set: { settings.width = Int($0.rounded()) }),
                    in: Double(ToolSettings.widths.lowerBound)...Double(ToolSettings.widths.upperBound))
                .accessibilityLabel("Width")
                .accessibilityValue("\(settings.width)")
                .help("Line width ([ and ], or Option with the up and down arrows)")
            }
        }
        if settings.tool.usesFillStyle {
            Picker("Style", selection: $settings.fillStyle) {
                ForEach(FillStyle.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
        }
        switch settings.tool {
        case .curve:
            Picker("Bends", selection: $settings.curveBends) {
                Text("One Bend").tag(1)
                Text("Two Bends").tag(2)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            .help("Drag to draw a line, then drag once for each bend. Drag any point to adjust it, and press Return to finish.")
        case .fill:
            tolerance($settings.tolerance, help: "How different a color can be and still be filled")
        case .eyedropper:
            Picker("Pick from", selection: $settings.colorSource) {
                Text("All Layers").tag(ColorSource.allLayers)
                Text("This Layer").tag(ColorSource.activeLayer)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
        case .text:
            textOptions
        case .selection:
            omitsBackground
        case .floodSelection:
            tolerance(
                $settings.selectionTolerance,
                help: "How different a color can be and still be selected. Changing it adjusts the last selection.")
            omitsBackground
        default:
            EmptyView()
        }
    }

    private var omitsBackground: some View {
        Toggle("Leave out background color", isOn: $settings.selectionOmitsBackground)
            .fixedSize(horizontal: false, vertical: true)
            .help("Pixels in the background color become transparent when you move or paste a selection")
    }

    private func tolerance(_ value: Binding<Int>, help: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Tolerance: \(value.wrappedValue)")
            Slider(
                value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                in: 0...255)
            .accessibilityLabel("Tolerance")
            .accessibilityValue("\(value.wrappedValue)")
            .help(help)
        }
    }
}
