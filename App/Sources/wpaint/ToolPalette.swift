// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The tools at the side of each window. Their options are in `OptionsBar`.
struct ToolPalette: View {
    static let width: CGFloat = 180

    let settings: ToolSettings

    var body: some View {
        ScrollView {
            VStack(spacing: 1) {
                ForEach(Tool.allCases) { toolButton($0) }
            }
            .padding(8)
        }
        .frame(width: Self.width)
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
}
