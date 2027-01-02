// Part of wpaint.
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import PaintCore

/// A text box on the canvas, for typing into a text layer. It is a subview of the canvas,
/// so it scrolls and zooms along. Turned or flipped text is shown upright meanwhile.
final class TextEditor: NSView, NSTextViewDelegate, NSTextStorageDelegate, NSLayoutManagerDelegate {
    let textView: TypingView
    /// Everything about the text except its words and their styles.
    private var settings: TextContent
    private let scale: CGSize
    private var paragraph: NSParagraphStyle
    /// Called when the text, its look or what is selected changes.
    var onChange: (() -> Void)?
    /// The last change to `settings`, to undo a drag of a slider in one go.
    private var lastChange: (name: String, time: Date)?
    private var corner = CGPoint.zero
    private let lineLayout = LineLayout()
    /// The text before `tryFont`, and the font that it shows instead.
    private var untried: (text: NSAttributedString, typing: [NSAttributedString.Key: Any], family: String?)?
    /// Space between the text and the box, on the canvas.
    private static let margin: CGFloat = 3

    /// Edits a text layer's text. `style` is for text that has none yet.
    init(_ layer: Layer, _ text: TextContent, style: TextContent.Style) {
        settings = text
        let turn = text.orientation
        let across = hypot(turn.a, turn.b)
        scale = CGSize(width: across, height: abs(turn.a * turn.d - turn.b * turn.c) / across)
        paragraph = text.paragraphStyle

        // This kind of layout lets us decide where each line goes. The newer one, which text
        // views use by default, doesn't.
        let storage = NSTextStorage(), layout = lineLayout
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        textView = TypingView(frame: .zero, textContainer: container)
        super.init(frame: .zero)

        textView.delegate = self
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFontPanel = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        textView.textContainerInset = .zero
        textView.drawsBackground = false
        // The usual colour is white in Dark Mode, and so is the canvas.
        textView.insertionPointColor = .controlAccentColor
        textView.setAccessibilityLabel("Text on the canvas")
        storage.delegate = self
        layout.delegate = self
        storage.setAttributedString(text.attributedString)
        textView.typingAttributes = (text.runs.last?.style ?? style).attributes(paragraph)
        textView.setSelectedRange(NSRange(location: storage.length, length: 0))
        addSubview(textView)

        updateLayout()
        if turn.b == 0, turn.c == 0, turn.a > 0, turn.d > 0 {
            corner = layer.textPosition.map { CGPoint(x: $0.x, y: $0.y) } ?? .zero
        } else if let corners = layer.textCorners {
            let middle = CGPoint(x: (corners[0].x + corners[2].x) / 2, y: (corners[0].y + corners[2].y) / 2)
            corner = CGPoint(
                x: middle.x - frame.width / 2 + Self.margin, y: middle.y - frame.height / 2 + Self.margin)
        }
        updateLayout()
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override var isFlipped: Bool { true }

    /// The text as it is now, including any that an input method is still working on.
    var content: TextContent {
        var result = settings
        result.runs = textView.attributedString().textRuns
        return result
    }

    /// The font and colour of whatever is typed next.
    var typingStyle: TextContent.Style { TextContent.Style(textView.typingAttributes) }

    /// The style of the first letter that `changeStyle` would affect.
    var chosenStyle: TextContent.Style {
        guard let storage = textView.textStorage, storage.length > 0 else { return typingStyle }
        let range = textView.selectedRange()
        return TextContent.Style(storage.attributes(at: range.length > 0 ? range.location : 0, effectiveRange: nil))
    }

    /// What `changeStyle` affects: the selected text, or all of it if none is selected.
    private var chosenRange: NSRange {
        let selected = textView.selectedRange()
        return selected.length > 0 ? selected : NSRange(location: 0, length: textView.textStorage?.length ?? 0)
    }

    private func changed(
        _ attributes: [NSAttributedString.Key: Any], _ change: (inout TextContent.Style) -> Void
    ) -> [NSAttributedString.Key: Any] {
        var style = TextContent.Style(attributes)
        change(&style)
        return style.attributes(paragraph)
    }

    /// Shows the chosen text in a font, without an undo step. Nil shows its own fonts again.
    func tryFont(_ family: String?) {
        guard let storage = textView.textStorage, family != nil || untried != nil else { return }
        let old = untried ?? (NSAttributedString(attributedString: storage), textView.typingAttributes, nil)
        untried = (old.text, old.typing, family)
        guard old.text.length == storage.length else { return }
        let range = chosenRange
        func style(_ attributes: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
            guard let family else { return attributes }
            return changed(attributes) { $0.setFamily(family) }
        }
        storage.beginEditing()
        old.text.enumerateAttributes(in: range) { attributes, range, _ in
            storage.setAttributes(style(attributes), range: range)
        }
        storage.endEditing()
        textView.typingAttributes = style(old.typing)
        updateLayout()
        onChange?()
    }

    /// Keeps the font as a single undo step, or goes back to the text's own.
    func finishTryingFont(keeps: Bool) {
        guard let family = untried?.family else {
            untried = nil
            return
        }
        tryFont(nil)
        untried = nil
        if keeps { changeStyle { $0.setFamily(family) } }
    }

    func changeStyle(_ change: (inout TextContent.Style) -> Void) {
        guard let storage = textView.textStorage else { return }
        let range = chosenRange
        let typing = changed(textView.typingAttributes, change)
        if range.length > 0, textView.shouldChangeText(in: range, replacementString: nil) {
            storage.beginEditing()
            storage.enumerateAttributes(in: range) { attributes, range, _ in
                storage.setAttributes(changed(attributes, change), range: range)
            }
            storage.endEditing()
            textView.didChangeText()
        }
        textView.typingAttributes = typing
        updateLayout()
        onChange?()
    }

    /// Changes anything but the words and their styles.
    func changeSettings(_ name: String, _ change: (inout TextContent) -> Void) {
        var new = settings
        change(&new)
        guard new != settings else { return }
        let isSameDrag = lastChange.map { $0.name == name && $0.time.timeIntervalSinceNow > -0.8 } ?? false
        if !isSameDrag { registerUndo(to: settings, name) }
        lastChange = (name, .now)
        show(new)
    }

    private func registerUndo(to old: TextContent, _ name: String) {
        textView.undoManager?.registerUndo(withTarget: self) { editor in
            editor.registerUndo(to: editor.settings, name)
            editor.lastChange = nil
            editor.show(old)
        }
        textView.undoManager?.setActionName(name)
    }

    private func show(_ new: TextContent) {
        settings = new
        paragraph = new.paragraphStyle
        if let storage = textView.textStorage {
            storage.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: storage.length))
        }
        textView.typingAttributes[.paragraphStyle] = paragraph
        updateLayout()
        onChange?()
    }

    /// Moves the cursor to a canvas position.
    func placeCursor(at point: CGPoint) {
        guard let superview else { return }
        let index = textView.characterIndexForInsertion(at: textView.convert(point, from: superview))
        textView.setSelectedRange(NSRange(location: index, length: 0))
    }

    // MARK: Layout

    private func updateLayout() {
        let content = content
        var measured = content.measured
        var size = measured.size
        if content.string.last?.isNewline ?? true {
            // The line that the cursor is on doesn't count as text yet.
            var longer = content
            longer.runs.append(TextContent.Run("x", typingStyle))
            measured = longer.measured
            size.height = measured.size.height
        }
        lineLayout.lines = Dictionary(measured.lines.map { ($0.start, $0) }) { first, _ in first }
        if let width = settings.boxWidth {
            size.width = CGFloat(width)
        } else {
            // The two layouts can disagree by a fraction, which mustn't wrap the last word.
            let unlimited = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
            let bounds = textView.attributedString().boundingRect(
                with: unlimited, options: [.usesLineFragmentOrigin, .usesFontLeading])
            size.width = max(size.width, bounds.width.rounded(.up) + 1, 8)
        }
        textView.textContainer?.size = NSSize(width: size.width, height: .greatestFiniteMagnitude)
        // A change to one line can move those above it, such as when it's the longest.
        if let storage = textView.textStorage {
            lineLayout.invalidateLayout(
                forCharacterRange: NSRange(location: 0, length: storage.length), actualCharacterRange: nil)
        }
        textView.frame = NSRect(x: 0, y: 0, width: size.width + 2, height: size.height)

        let margin = CGSize(width: Self.margin / scale.width, height: Self.margin / scale.height)
        needsDisplay = true
        superview?.setNeedsDisplay(frame)
        frame = NSRect(
            x: corner.x - Self.margin, y: corner.y - Self.margin,
            width: size.width * scale.width + 2 * Self.margin,
            height: size.height * scale.height + 2 * Self.margin)
        bounds = NSRect(
            x: -margin.width, y: -margin.height,
            width: size.width + 2 * margin.width, height: size.height + 2 * margin.height)
    }

    /// Puts each line exactly where the finished text will have it.
    func layoutManager(
        _ layout: NSLayoutManager, shouldSetLineFragmentRect rect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect used: UnsafeMutablePointer<NSRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
        in container: NSTextContainer, forGlyphRange range: NSRange
    ) -> Bool {
        guard let line = lineLayout.lines[layout.characterIndexForGlyph(at: range.location)], line.bottom > rect.pointee.minY
        else { return false }
        baselineOffset.pointee = line.baseline - rect.pointee.minY
        rect.pointee.size.height = line.bottom - rect.pointee.minY
        used.pointee.origin.y = rect.pointee.minY
        used.pointee.size.height = rect.pointee.height
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let zoom = enclosingScrollView?.magnification ?? 1
        let line = CGSize(width: 1 / (zoom * scale.width), height: 1 / (zoom * scale.height))
        NSColor.controlAccentColor.setFill()
        for edge in [
            NSRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: line.height),
            NSRect(x: bounds.minX, y: bounds.maxY - line.height, width: bounds.width, height: line.height),
            NSRect(x: bounds.minX, y: bounds.minY, width: line.width, height: bounds.height),
            NSRect(x: bounds.maxX - line.width, y: bounds.minY, width: line.width, height: bounds.height),
        ] { edge.fill() }
    }

    /// The edge belongs to the text, so a click there shouldn't finish it.
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(textView) }

    // MARK: Changes

    func textDidChange(_ notification: Notification) {
        updateLayout()
        onChange?()
    }

    func textViewDidChangeSelection(_ notification: Notification) { onChange?() }

    func textViewDidChangeTypingAttributes(_ notification: Notification) { onChange?() }

    /// Keeps only what a text layer can have, so that pasted text looks the same here as it
    /// will on the canvas.
    func textStorage(
        _ storage: NSTextStorage, willProcessEditing edited: NSTextStorageEditActions, range: NSRange,
        changeInLength delta: Int
    ) {
        guard edited.contains(.editedAttributes) || edited.contains(.editedCharacters), range.length > 0
        else { return }
        storage.enumerateAttributes(in: range) { attributes, range, _ in
            for key in attributes.keys where !Self.kept.contains(key) { storage.removeAttribute(key, range: range) }
            // Hidden system fonts can't be found again by their name.
            if let font = attributes[.font] as? NSFont, font.fontName.hasPrefix(".") {
                let visible = NSFontManager.shared.convert(font, toFamily: "Helvetica Neue")
                storage.addAttribute(.font, value: visible, range: range)
            }
        }
        // Each paragraph starts on the side that its language does, as in the finished text.
        // Left to itself, the text view would start them all on the left.
        let text = storage.string as NSString
        let paragraphs = text.paragraphRange(for: range)
        text.enumerateSubstrings(in: paragraphs, options: .byParagraphs) { words, _, range, _ in
            let isRightToLeft = words?.startsRightToLeft ?? false
            let style = self.paragraph.mutableCopy() as! NSMutableParagraphStyle
            style.baseWritingDirection = isRightToLeft ? .rightToLeft : .leftToRight
            if style.alignment == .natural { style.alignment = isRightToLeft ? .right : .left }
            storage.addAttribute(.paragraphStyle, value: style, range: range)
        }
    }

    private static let kept: Set<NSAttributedString.Key> = [
        .font, .foregroundColor, .underlineStyle, .kern, .ligature, .baselineOffset, .superscript,
        .paragraphStyle,
    ]
}

/// Also places the empty line after a line break at the end, which has no letters yet.
/// AppKit allows layout on any thread, but text views only use the main one.
nonisolated private final class LineLayout: NSLayoutManager {
    /// Where the finished text will have its lines, by their first character.
    nonisolated(unsafe) var lines: [Int: TextContent.LinePosition] = [:]

    override func setExtraLineFragmentRect(_ rect: NSRect, usedRect: NSRect, textContainer: NSTextContainer) {
        var rect = rect, usedRect = usedRect
        if let line = lines[textStorage?.length ?? 0], line.bottom > rect.minY {
            rect.size.height = line.bottom - rect.minY
            usedRect.size.height = rect.height
        }
        super.setExtraLineFragmentRect(rect, usedRect: usedRect, textContainer: textContainer)
    }
}

/// The text view inside, with its own undo history. Undoing what was typed mustn't touch the
/// image, and the image can't be undone while there is a text box on it.
final class TypingView: NSTextView {
    private let typing = UndoManager()
    var onFinish: (() -> Void)?
    var onCancel: (() -> Void)?

    override var undoManager: UndoManager? { typing }

    @objc func undo(_ sender: Any?) { typing.undo() }
    @objc func redo(_ sender: Any?) { typing.redo() }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo):
            item.title = typing.undoMenuItemTitle
            return typing.canUndo
        case #selector(redo):
            item.title = typing.redoMenuItemTitle
            return typing.canRedo
        default:
            return super.validateMenuItem(item)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let isReturn = ["\r", "\u{3}"].contains(event.charactersIgnoringModifiers)
        guard isReturn, event.modifierFlags.contains(.command), window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        onFinish?()
        return true
    }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    /// The Colors window tells the text about every colour, even one that is meant for
    /// something else, such as the shadow. Then one of the window's colour buttons is active.
    override func changeColor(_ sender: Any?) {
        if window?.contentView?.hasActiveColorWell != true { super.changeColor(sender) }
    }

    // Raised text is stored as its height. The usual commands store a number of steps
    // instead, which "Use Default" and older text wouldn't agree on.

    override func superscript(_ sender: Any?) { changeBaseline { $1 + $0 * 0.35 } }
    override func `subscript`(_ sender: Any?) { changeBaseline { $1 - $0 * 0.35 } }
    override func unscript(_ sender: Any?) { changeBaseline { _, _ in 0 } }

    /// `change` gets the font size and the current height.
    private func changeBaseline(_ change: (CGFloat, CGFloat) -> CGFloat) {
        func changed(_ attributes: [NSAttributedString.Key: Any]) -> CGFloat {
            change((attributes[.font] as? NSFont)?.pointSize ?? 12, attributes[.baselineOffset] as? CGFloat ?? 0)
        }
        let range = selectedRange()
        guard range.length > 0, let storage = textStorage else {
            typingAttributes[.baselineOffset] = changed(typingAttributes)
            return
        }
        guard shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing()
        storage.enumerateAttributes(in: range) { attributes, range, _ in
            storage.addAttribute(.baselineOffset, value: changed(attributes), range: range)
        }
        storage.endEditing()
        didChangeText()
    }
}

extension TextContent.Style {
    fileprivate init(_ attributes: [NSAttributedString.Key: Any]) {
        let font = attributes[.font] as? NSFont
        // AppKit picks another font for characters that the chosen one lacks. If that is a
        // hidden one, drawing the text will find it again by itself.
        let name = font.flatMap { $0.fontName.hasPrefix(".") ? nil : $0.fontName }
        let color = (attributes[.foregroundColor] as? NSColor).map { Pixel($0) }
        self.init(fontName: name ?? "Helvetica", fontSize: Double(font?.pointSize ?? 12), color: color ?? .black)
        isUnderlined = (attributes[.underlineStyle] as? Int ?? 0) != 0
        kerning = attributes[.kern] as? Double
        ligatures = attributes[.ligature] as? Int
        // Pasted text can have steps, which are about a third of its size.
        baselineOffset = Double(attributes[.baselineOffset] as? CGFloat ?? 0)
            + Double(attributes[.superscript] as? Int ?? 0) * fontSize * 0.35
    }

    fileprivate func attributes(_ paragraph: NSParagraphStyle) -> [NSAttributedString.Key: Any] {
        var result: [NSAttributedString.Key: Any] = [
            // Replaces a missing font in the same way as drawing the text does.
            .font: CTFontCreateWithName(fontName as CFString, fontSize, nil) as NSFont,
            .foregroundColor: color.color, .paragraphStyle: paragraph,
        ]
        if isUnderlined { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if let kerning { result[.kern] = kerning }
        if let ligatures { result[.ligature] = ligatures }
        if baselineOffset != 0 { result[.baselineOffset] = baselineOffset }
        return result
    }
}

extension String {
    /// Whether the first letter belongs to a script that is written from right to left.
    var startsRightToLeft: Bool {
        for scalar in unicodeScalars {
            switch scalar.value {
            case 0x200e: return false  // Invisible marks that only set the direction.
            case 0x200f, 0x061c: return true
            case 0x0590...0x08ff, 0xfb1d...0xfdff, 0xfe70...0xfeff, 0x10800...0x10fff, 0x1e800...0x1efff:
                if scalar.properties.isAlphabetic { return true }
            default:
                if scalar.properties.isAlphabetic { return false }
            }
        }
        return false
    }
}

extension NSView {
    var hasActiveColorWell: Bool {
        (self as? NSColorWell)?.isActive == true || subviews.contains(where: \.hasActiveColorWell)
    }
}

extension TextContent {
    fileprivate var paragraphStyle: NSParagraphStyle {
        let result = NSMutableParagraphStyle()
        result.alignment = switch alignment {
        case .natural: .natural
        case .left: .left
        case .center: .center
        case .right: .right
        case .justified: .justified
        }
        result.lineHeightMultiple = lineSpacing
        return result
    }

    fileprivate var attributedString: NSAttributedString {
        let result = NSMutableAttributedString()
        for run in runs {
            result.append(NSAttributedString(string: run.text, attributes: run.style.attributes(.default)))
        }
        return result
    }
}

extension NSAttributedString {
    fileprivate var textRuns: [TextContent.Run] {
        var result: [TextContent.Run] = []
        enumerateAttributes(in: NSRange(location: 0, length: length)) { attributes, range, _ in
            let text = attributedSubstring(from: range).string.replacingOccurrences(of: "\u{fffc}", with: "")
            let style = TextContent.Style(attributes)
            if result.last?.style == style {
                result[result.count - 1].text += text
            } else if !text.isEmpty {
                result.append(TextContent.Run(text, style))
            }
        }
        return result
    }
}
