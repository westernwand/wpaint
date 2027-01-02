// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Shows the chosen font, and opens a list to choose another.
struct FontButton: NSViewRepresentable {
    let family: String
    let tools: ToolController

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: family, target: context.coordinator, action: #selector(Coordinator.open))
        button.image = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)
        button.imagePosition = .imageTrailing
        button.imageHugsTitle = false
        button.alignment = .left
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.lineBreakMode = .byTruncatingTail
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.toolTip = "Choose a font"
        // VoiceOver asks the cell, which would name the arrows.
        button.cell?.setAccessibilityLabel("Font")
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.parent = self
        button.title = family
        button.isEnabled = context.environment.isEnabled
        button.cell?.setAccessibilityValue(family)
    }

    static func dismantleNSView(_ button: NSButton, coordinator: Coordinator) { coordinator.popover?.close() }

    final class Coordinator: NSObject, NSPopoverDelegate {
        var parent: FontButton?
        private(set) var popover: NSPopover?

        @objc func open(_ button: NSButton) {
            guard let parent, popover == nil else { return }
            let picker = FontPicker(current: parent.family, tools: parent.tools)
            let popover = NSPopover()
            popover.contentViewController = picker
            popover.behavior = .transient
            popover.delegate = self
            picker.onClose = { [weak popover] in popover?.close() }
            self.popover = popover
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
        }

        func popoverWillClose(_ notification: Notification) {
            // A click elsewhere keeps the font that the text has by now.
            (popover?.contentViewController as? FontPicker)?.finish(keeps: true)
            popover = nil
        }
    }
}

/// A list of fonts to search. Moving through it shows each font on the text.
final class FontPicker: NSViewController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    enum Row: Equatable {
        case title(String)
        case font(String)

        var family: String? { if case .font(let family) = self { family } else { nil } }
    }

    let searchField = NSSearchField()
    let table = NSTableView()
    var onClose: (() -> Void)?
    private(set) var rows: [Row] = []
    private let current: String
    private let tools: ToolController
    private let defaults: UserDefaults
    private let emptyLabel = NSTextField(labelWithString: "No fonts found")
    private var tried: String?
    private var isFinished = false
    private var isLaidOut = false
    /// Only the user's own moves through the list try fonts.
    private var isUpdating = false

    init(current: String, tools: ToolController, defaults: UserDefaults = .standard) {
        self.current = current
        self.tools = tools
        self.defaults = defaults
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func loadView() {
        searchField.placeholderString = "Search fonts"
        searchField.setAccessibilityLabel("Search fonts")
        searchField.delegate = self

        let column = NSTableColumn(identifier: .init("Font"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.rowHeight = 26
        table.allowsEmptySelection = true
        table.refusesFirstResponder = true  // The search field keeps the keyboard.
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.setAccessibilityLabel("Fonts")

        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        emptyLabel.textColor = .secondaryLabelColor

        view = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 360))
        for part in [searchField, scrollView, emptyLabel] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 280),
            view.heightAnchor.constraint(equalToConstant: 360),
            searchField.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 30),
        ])
        showRows()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(searchField)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard !isLaidOut else { return }
        isLaidOut = true
        table.sizeLastColumnToFit()
        center(table.selectedRow)
    }

    // MARK: List

    /// The families whose names contain every word of `search`. Names that start with it come first.
    static func families(matching search: String) -> [String] {
        let words = search.split(whereSeparator: \.isWhitespace)
        let found = FontChoice.families.filter { family in
            words.allSatisfy { family.localizedStandardContains($0) }
        }
        func starts(_ family: String) -> Bool {
            family.range(of: search, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
        }
        return found.filter(starts) + found.filter { !starts($0) }
    }

    private func showRows() {
        let search = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        if search.isEmpty {
            let recent = RecentFonts.load(from: defaults)
            rows = FontChoice.families.map(Row.font)
            if !recent.isEmpty { rows = [.title("Recent")] + recent.map(Row.font) + [.title("All Fonts")] + rows }
        } else {
            rows = Self.families(matching: search).map(Row.font)
        }
        emptyLabel.isHidden = !rows.isEmpty
        isUpdating = true
        table.reloadData()
        let chosen = search.isEmpty ? rows.lastIndex(of: .font(current)) : rows.indices.first
        if let chosen { table.selectRowIndexes([chosen], byExtendingSelection: false) } else { table.deselectAll(nil) }
        isUpdating = false
        if search.isEmpty { center(table.selectedRow) } else { table.scroll(.zero) }
    }

    private func center(_ row: Int) {
        guard row >= 0, let clip = table.enclosingScrollView?.contentView else { return }
        table.scroll(NSPoint(x: 0, y: max(table.rect(ofRow: row).midY - clip.bounds.height / 2, 0)))
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows[row].family != nil }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { FontRowView() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .title(let title): FontNameView(title, font: .boldSystemFont(ofSize: 11), isTitle: true)
        case .font(let family): FontNameView(family, font: FontChoice.sample(of: family), isTitle: false)
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdating, !isFinished, let family = selected else { return }
        tried = family
        tools.tryFont(family)
    }

    // MARK: Choosing

    private var selected: String? {
        rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].family : nil
    }

    @objc private func clicked() {
        guard rows.indices.contains(table.clickedRow), rows[table.clickedRow].family != nil else { return }
        choose()
    }

    /// Keeps the font that is highlighted.
    private func choose() {
        guard let family = selected else { return NSSound.beep() }
        if family != tried, family != current || tried != nil {
            tried = family
            tools.tryFont(family)
        }
        finish(keeps: true)
        onClose?()
    }

    func finish(keeps: Bool) {
        guard !isFinished else { return }
        isFinished = true
        tools.finishTryingFont(keeps: keeps)
        if keeps, let tried { RecentFonts.add(tried, to: defaults) }
    }

    private func move(by step: Int) {
        var row = table.selectedRow + step
        while rows.indices.contains(row), rows[row].family == nil { row += step }
        guard rows.indices.contains(row) else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func controlTextDidChange(_ notification: Notification) {
        // The highlighted font is another one now, so the text goes back to its own.
        tried = nil
        tools.tryFont(nil)
        showRows()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        // These keys belong to an input method while it is working on a word.
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.moveDown): move(by: 1)
        case #selector(NSResponder.moveUp): move(by: -1)
        case #selector(NSResponder.insertNewline): choose()
        case #selector(NSResponder.cancelOperation):
            finish(keeps: false)
            onClose?()
        default: return false
        }
        return true
    }
}

/// The fonts chosen last, newest first.
enum RecentFonts {
    static let key = "recentFonts"
    static let limit = 5

    static func load(from defaults: UserDefaults) -> [String] {
        (defaults.stringArray(forKey: key) ?? []).filter(FontChoice.families.contains)
    }

    static func add(_ family: String, to defaults: UserDefaults) {
        let others = load(from: defaults).filter { $0 != family }
        defaults.set(Array(([family] + others).prefix(limit)), forKey: key)
    }
}

/// Stays in the accent color, although the search field has the keyboard.
private final class FontRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { true }
        set {}
    }
}

/// Draws a name on a fixed line. Labels would push fonts with tall letters out of their row.
private final class FontNameView: NSTableCellView {
    private let name: String
    private let font: NSFont
    private let isTitle: Bool

    init(_ name: String, font: NSFont, isTitle: Bool) {
        self.name = name
        self.font = font
        self.isTitle = isTitle
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(name)
        setAccessibilityValue(name)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override var backgroundStyle: NSView.BackgroundStyle { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let color: NSColor =
            isTitle ? .secondaryLabelColor : backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .labelColor
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: name, attributes: [.font: font, .foregroundColor: color]))
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: 12, y: 8)
        CTLineDraw(line, context)
    }
}

extension FontChoice {
    /// The family's own font for its name, or the system's if it has no such letters.
    static func sample(of family: String) -> NSFont {
        let system = NSFont.systemFont(ofSize: 14)
        guard let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 14),
            font.mostCompatibleStringEncoding != NSSymbolStringEncoding,
            !font.fontDescriptor.symbolicTraits.contains(.classSymbolic),
            font.coveredCharacterSet.isSuperset(of: CharacterSet(charactersIn: family))
        else { return system }
        return font
    }
}
