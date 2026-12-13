// MarkdownEditor.swift — a Raycast-style markdown editor for task notes.
//
// The text is plain markdown (that's what gets saved), styled as you type. Markdown symbols are
// hidden except on the line you're editing, checkboxes and bullets are drawn, and the first line
// is the task's title.
//
// Shortcuts: ⌘B bold · ⌘I italic · ⌘E code · ⌘K link · ⇧⌘X strikethrough · ⇧⌘L checklist
//            Return continues a list · Tab / ⇧Tab indent · click a checkbox to tick it
//            ⌘-click a link to open it · ⌘F find · Esc goes back

import AppKit
import SwiftUI

extension NSAttributedString.Key {
    static let mdHidden = NSAttributedString.Key("FloatingTodo.hidden")
    static let mdCheckbox = NSAttributedString.Key("FloatingTodo.checkbox")
    static let mdBullet = NSAttributedString.Key("FloatingTodo.bullet")
    static let mdRule = NSAttributedString.Key("FloatingTodo.rule")
    static let mdQuote = NSAttributedString.Key("FloatingTodo.quote")
    static let mdLink = NSAttributedString.Key("FloatingTodo.link")
}

// MARK: - SwiftUI wrapper

struct MarkdownEditor: NSViewRepresentable {
    /// The starting text. Later edits live in the text view; they're reported through `onChange`.
    let text: String
    let onChange: (String) -> Void
    let onEscape: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onChange: onChange)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = MarkdownTextView.make()
        textView.string = text
        textView.delegate = context.coordinator
        textView.onEscape = onEscape
        textView.restyle()

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.onChange = onChange
        (scrollView.documentView as? MarkdownTextView)?.onEscape = onEscape
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var onChange: (String) -> Void

        init(onChange: @escaping (String) -> Void) {
            self.onChange = onChange
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? MarkdownTextView else { return }
            textView.restyle()
            onChange(textView.string)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            (notification.object as? MarkdownTextView)?.selectionDidChange()
        }
    }
}

// MARK: - Look

enum EditorStyle {
    static let body = NSFont.systemFont(ofSize: 13.5)
    static let title = rounded(19, .bold)
    /// Same orange as the rest of the app (and Floating Timer).
    static let accent = NSColor.systemOrange
    static let mono = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    static let codeBackground = NSColor.labelColor.withAlphaComponent(0.08)

    static func heading(_ level: Int) -> NSFont {
        switch level {
        case 1: return rounded(18, .bold)
        case 2: return rounded(15.5, .bold)
        case 3: return NSFont.systemFont(ofSize: 14, weight: .semibold)
        default: return NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        }
    }

    /// The system font in its rounded design, like the SwiftUI side of the app.
    static func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = font.fontDescriptor.withDesign(.rounded) else { return font }
        return NSFont(descriptor: descriptor, size: size) ?? font
    }

    static func paragraph(indent: CGFloat = 0) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        style.paragraphSpacing = 3
        style.headIndent = indent
        return style
    }

    static var base: [NSAttributedString.Key: Any] {
        [.font: body, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph()]
    }

    /// Width of some text in the body font, for hanging indents under list markers.
    static func width(_ text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: body]).width
    }
}

private enum Patterns {
    static func make(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [])
    }

    static let heading = make(#"^(#{1,6})[ \t]+"#)
    static let quote = make(#"^>[ \t]?"#)
    static let checklist = make(#"^([ \t]*)([-*+][ \t]+)(\[[ xX]\])"#)
    static let bullet = make(#"^([ \t]*)([-*+])[ \t]+"#)
    static let ordered = make(#"^([ \t]*)(\d+[.)])[ \t]+"#)
    static let rule = make(#"^[ \t]*([-*_])([ \t]*\1){2,}[ \t]*$"#)
    static let inlineCode = make(#"`[^`\n]+`"#)
    static let bold = make(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    static let italicStar = make(#"(?<![*\w])\*(?![\s*])(.+?)(?<![\s*])\*(?![*\w])"#)
    static let italicUnderscore = make(#"(?<![_\w])_(?![\s_])(.+?)(?<![\s_])_(?![_\w])"#)
    static let strike = make(#"~~(?=\S)(.+?)(?<=\S)~~"#)
    static let link = make(#"\[([^\]\n]+)\]\(([^)\s]+)\)"#)
    static let bareURL = make(#"https?://[^\s<>()]*[^\s<>().,;:!?'"]"#)
    static let tag = make(#"(?<![\w#&/])#[A-Za-z][\w-]*"#)
    static let listPrefix = make(#"^([ \t]*)([-*+][ \t]+\[[ xX]\][ \t]+|[-*+][ \t]+|\d+[.)][ \t]+)"#)
    static let orderedPrefix = make(#"^([ \t]*)(\d+)([.)])[ \t]+$"#)
}

// MARK: - Text view

final class MarkdownTextView: NSTextView {
    var onEscape: (() -> Void)?

    private var ownedStorage: NSTextStorage?   // the text view doesn't keep its own text storage alive
    private var needsFocus = true
    private var revealed = NSRange(location: NSNotFound, length: 0)

    /// Builds the text view on a TextKit 1 stack, which the drawing and hiding below rely on.
    static func make() -> MarkdownTextView {
        let storage = NSTextStorage()
        let layoutManager = MarkdownLayoutManager()
        layoutManager.delegate = GlyphHider.shared
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        let view = MarkdownTextView(frame: .zero, textContainer: container)
        view.ownedStorage = storage
        view.configure()
        return view
    }

    private func configure() {
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFontPanel = false
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        smartInsertDeleteEnabled = false
        isContinuousSpellCheckingEnabled = true
        drawsBackground = false
        textContainerInset = NSSize(width: 10, height: 10)
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        font = EditorStyle.body
        textColor = .labelColor
        insertionPointColor = EditorStyle.accent
        typingAttributes = EditorStyle.base
    }

    // MARK: Focus and sizing

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard needsFocus, let window = self.window else { return }
        needsFocus = false
        Task { @MainActor [weak self] in
            guard let self else { return }
            window.makeFirstResponder(self)
            let end = (self.string as NSString).length
            self.setSelectedRange(NSRange(location: end, length: 0))
            self.scrollRangeToVisible(NSRange(location: end, length: 0))
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        guard let clipView = superview as? NSClipView else { return }
        clipView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(fillClipView),
                                               name: NSView.frameDidChangeNotification, object: clipView)
        fillClipView()
    }

    /// Keeps the text view at least as tall as the visible area, so clicking anywhere places the cursor.
    @objc private func fillClipView() {
        guard let clipView = superview as? NSClipView else { return }
        minSize = NSSize(width: 0, height: clipView.bounds.height)
        sizeToFit()
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { restyleSoon() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { restyleSoon() }
        return accepted
    }

    private func restyleSoon() {
        Task { @MainActor [weak self] in self?.restyle() }
    }

    // MARK: Styling

    /// The paragraphs that show their markdown symbols: the ones the cursor or selection touches.
    private func activeParagraphs(in text: NSString) -> NSRange {
        let none = NSRange(location: NSNotFound, length: 0)
        guard window?.firstResponder === self else { return none }
        let selection = selectedRange()
        guard selection.location != NSNotFound, NSMaxRange(selection) <= text.length else { return none }
        return text.paragraphRange(for: selection)
    }

    func selectionDidChange() {
        // While the mouse is down (dragging a selection) wait, so text doesn't shift under the pointer.
        guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
        restyleIfSelectionMoved()
    }

    private func restyleIfSelectionMoved() {
        let active = activeParagraphs(in: string as NSString)
        if !NSEqualRanges(active, revealed) { restyle() }
    }

    /// Re-applies all styling. Notes are small, so the whole text is redone on every change.
    func restyle() {
        guard let storage = textStorage, !hasMarkedText() else { return }
        let text = storage.string as NSString
        let string = text as String
        let active = activeParagraphs(in: text)
        revealed = active

        storage.beginEditing()
        storage.setAttributes(EditorStyle.base, range: NSRange(location: 0, length: text.length))
        var codeRanges: [NSRange] = []
        var lineStart = 0
        var lineNumber = 0
        var inFence = false
        while lineStart < text.length {
            let lineRange = text.lineRange(for: NSRange(location: lineStart, length: 0))
            let content = MarkdownTextView.contentRange(of: lineRange, in: text)
            let isActive = NSIntersectionRange(lineRange, active).length > 0
            let trimmed = text.substring(with: content).trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                storage.addAttributes([.font: EditorStyle.mono, .foregroundColor: NSColor.tertiaryLabelColor], range: content)
                if !isActive { storage.addAttribute(.mdHidden, value: true, range: content) }
                inFence.toggle()
                codeRanges.append(lineRange)
            } else if inFence {
                storage.addAttributes([.font: EditorStyle.mono, .backgroundColor: EditorStyle.codeBackground], range: content)
                codeRanges.append(lineRange)
            } else {
                styleLine(content, number: lineNumber, active: isActive, string: string, text: text, storage: storage)
            }
            lineStart = NSMaxRange(lineRange)
            lineNumber += 1
        }
        styleInline(string: string, text: text, storage: storage, codeRanges: codeRanges, active: active)
        storage.endEditing()
        typingAttributes = EditorStyle.base
    }

    private func styleLine(_ content: NSRange, number: Int, active: Bool, string: String, text: NSString, storage: NSTextStorage) {
        guard content.length > 0 else { return }

        func syntax(_ range: NSRange) {
            guard range.length > 0 else { return }
            storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: range)
            if !active { storage.addAttribute(.mdHidden, value: true, range: range) }
        }
        func indent(_ visiblePrefix: String) {
            storage.addAttribute(.paragraphStyle, value: EditorStyle.paragraph(indent: EditorStyle.width(visiblePrefix)), range: content)
        }

        if number == 0 {
            storage.addAttribute(.font, value: EditorStyle.title, range: content)
        }

        // --- or *** on its own line: a divider.
        if Patterns.rule?.firstMatch(in: string, options: [], range: content) != nil {
            if active {
                syntax(content)
            } else {
                storage.addAttributes([.foregroundColor: NSColor.clear, .mdRule: true], range: content)
            }
            return
        }

        // # Heading
        if let match = Patterns.heading?.firstMatch(in: string, options: [], range: content) {
            storage.addAttribute(.font, value: EditorStyle.heading(match.range(at: 1).length), range: content)
            syntax(match.range)
            return
        }

        // > Quote
        if let match = Patterns.quote?.firstMatch(in: string, options: [], range: content) {
            storage.addAttributes([.foregroundColor: NSColor.secondaryLabelColor, .mdQuote: true,
                                   .paragraphStyle: EditorStyle.paragraph(indent: 14)], range: content)
            syntax(match.range)
            return
        }

        // - [ ] Checklist item
        if let match = Patterns.checklist?.firstMatch(in: string, options: [], range: content) {
            let leading = match.range(at: 1)
            let marker = match.range(at: 2)
            let box = match.range(at: 3)
            let checked = text.substring(with: NSRange(location: box.location + 1, length: 1)).lowercased() == "x"
            syntax(marker)
            storage.addAttributes([.foregroundColor: NSColor.clear, .mdCheckbox: checked], range: box)
            if checked, NSMaxRange(box) < NSMaxRange(content) {
                let rest = NSRange(location: NSMaxRange(box), length: NSMaxRange(content) - NSMaxRange(box))
                storage.addAttributes([.foregroundColor: NSColor.secondaryLabelColor,
                                       .strikethroughStyle: NSUnderlineStyle.single.rawValue], range: rest)
            }
            let visible = text.substring(with: leading) + (active ? text.substring(with: marker) : "") + "[ ] "
            indent(visible)
            return
        }

        // - Bullet
        if let match = Patterns.bullet?.firstMatch(in: string, options: [], range: content) {
            let bullet = match.range(at: 2)
            if active {
                syntax(bullet)
            } else {
                storage.addAttributes([.foregroundColor: NSColor.clear, .mdBullet: true], range: bullet)
            }
            indent(text.substring(with: match.range))
            return
        }

        // 1. Numbered item
        if let match = Patterns.ordered?.firstMatch(in: string, options: [], range: content) {
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: match.range(at: 2))
            indent(text.substring(with: match.range))
        }
    }

    private func styleInline(string: String, text: NSString, storage: NSTextStorage, codeRanges: [NSRange], active: NSRange) {
        let all = NSRange(location: 0, length: text.length)
        var excluded = codeRanges

        func isExcluded(_ range: NSRange) -> Bool {
            excluded.contains { NSIntersectionRange($0, range).length > 0 }
        }
        func isActive(_ range: NSRange) -> Bool {
            NSIntersectionRange(range, active).length > 0
        }
        func syntax(_ range: NSRange, _ show: Bool) {
            guard range.length > 0 else { return }
            storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: range)
            if !show { storage.addAttribute(.mdHidden, value: true, range: range) }
        }
        func matches(_ pattern: NSRegularExpression?) -> [NSTextCheckingResult] {
            pattern?.matches(in: string, options: [], range: all) ?? []
        }

        // `code`
        for match in matches(Patterns.inlineCode) where !isExcluded(match.range) {
            let show = isActive(match.range)
            let inner = NSRange(location: match.range.location + 1, length: match.range.length - 2)
            storage.addAttributes([.font: EditorStyle.mono, .backgroundColor: EditorStyle.codeBackground], range: inner)
            syntax(NSRange(location: match.range.location, length: 1), show)
            syntax(NSRange(location: NSMaxRange(match.range) - 1, length: 1), show)
            excluded.append(match.range)
        }

        // [label](url)
        for match in matches(Patterns.link) where !isExcluded(match.range) {
            let show = isActive(match.range)
            let label = match.range(at: 1)
            let tail = NSRange(location: NSMaxRange(label), length: NSMaxRange(match.range) - NSMaxRange(label))
            storage.addAttributes([.foregroundColor: NSColor.linkColor,
                                   .mdLink: text.substring(with: match.range(at: 2))], range: label)
            syntax(NSRange(location: match.range.location, length: 1), show)
            syntax(tail, show)
            excluded.append(tail)
        }

        // https://… on its own
        for match in matches(Patterns.bareURL) where !isExcluded(match.range) {
            storage.addAttributes([.foregroundColor: NSColor.linkColor,
                                   .mdLink: text.substring(with: match.range)], range: match.range)
            excluded.append(match.range)
        }

        // **bold**, *italic*, _italic_, ~~strikethrough~~
        func emphasize(_ pattern: NSRegularExpression?, marker: Int, trait: NSFontTraitMask?) {
            for match in matches(pattern) where !isExcluded(match.range) && match.range.length > marker * 2 {
                let show = isActive(match.range)
                let inner = NSRange(location: match.range.location + marker, length: match.range.length - marker * 2)
                if let trait {
                    addTrait(trait, to: inner, in: storage)
                } else {
                    storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                           .foregroundColor: NSColor.secondaryLabelColor], range: inner)
                }
                syntax(NSRange(location: match.range.location, length: marker), show)
                syntax(NSRange(location: NSMaxRange(match.range) - marker, length: marker), show)
            }
        }
        emphasize(Patterns.bold, marker: 2, trait: .boldFontMask)
        emphasize(Patterns.italicStar, marker: 1, trait: .italicFontMask)
        emphasize(Patterns.italicUnderscore, marker: 1, trait: .italicFontMask)
        emphasize(Patterns.strike, marker: 2, trait: nil)

        // #tags
        for match in matches(Patterns.tag) where !isExcluded(match.range) {
            storage.addAttribute(.foregroundColor, value: EditorStyle.accent, range: match.range)
        }
    }

    private func addTrait(_ trait: NSFontTraitMask, to range: NSRange, in storage: NSTextStorage) {
        let fonts = NSFontManager.shared
        storage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            let font = (value as? NSFont) ?? EditorStyle.body
            let converted = fonts.convert(font, toHaveTrait: trait)
            if trait == .italicFontMask, !fonts.traits(of: converted).contains(.italicFontMask) {
                storage.addAttribute(.obliqueness, value: 0.18, range: subrange)   // no italic face: slant it
            } else {
                storage.addAttribute(.font, value: converted, range: subrange)
            }
        }
    }

    static func contentRange(of line: NSRange, in text: NSString) -> NSRange {
        var end = NSMaxRange(line)
        while end > line.location {
            let character = text.character(at: end - 1)
            if character == 10 || character == 13 { end -= 1 } else { break }
        }
        return NSRange(location: line.location, length: end - line.location)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let box = checkboxRange(at: point) {
            toggleCheckbox(box)
            return
        }
        if event.modifierFlags.contains(.command), let url = linkURL(at: point) {
            NSWorkspace.shared.open(url)
            return
        }
        super.mouseDown(with: event)
        restyleIfSelectionMoved()   // the mouse is up now
    }

    private func checkboxRange(at point: NSPoint) -> NSRange? {
        guard let manager = layoutManager, let container = textContainer,
              let storage = textStorage, storage.length > 0 else { return nil }
        let inContainer = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = manager.glyphIndex(for: inContainer, in: container)
        let index = manager.characterIndexForGlyph(at: glyph)
        guard index < storage.length else { return nil }
        var box = NSRange(location: 0, length: 0)
        guard storage.attribute(.mdCheckbox, at: index, effectiveRange: &box) != nil else { return nil }
        let glyphs = manager.glyphRange(forCharacterRange: box, actualCharacterRange: nil)
        let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
        return rect.insetBy(dx: -3, dy: -2).contains(inContainer) ? box : nil
    }

    private func toggleCheckbox(_ box: NSRange) {
        let text = string as NSString
        let mark = NSRange(location: box.location + 1, length: 1)
        let checked = text.substring(with: mark).lowercased() == "x"
        let selection = selectedRanges
        replace(mark, with: checked ? " " : "x")
        selectedRanges = selection
    }

    private func linkURL(at point: NSPoint) -> URL? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        let index = characterIndexForInsertion(at: point)
        for candidate in [index, index - 1] where candidate >= 0 && candidate < storage.length {
            if let value = storage.attribute(.mdLink, at: candidate, effectiveRange: nil) as? String,
               let url = URL(string: value) {
                return url
            }
        }
        return nil
    }

    // MARK: Keyboard

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command {
            switch key {
            case "b": wrapSelection(in: "**"); return true
            case "i": wrapSelection(in: "*"); return true
            case "e": wrapSelection(in: "`"); return true
            case "k": insertLink(); return true
            case "f":
                let item = NSMenuItem()
                item.tag = NSTextFinder.Action.showFindInterface.rawValue
                performFindPanelAction(item)
                return true
            default: break
            }
        } else if flags == [.command, .shift] {
            switch key {
            case "x": wrapSelection(in: "~~"); return true
            case "l": toggleChecklist(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Return inside a list starts the next item; Return on an empty item ends the list.
    override func insertNewline(_ sender: Any?) {
        let text = string as NSString
        let selection = selectedRange()
        guard selection.location != NSNotFound, let pattern = Patterns.listPrefix else {
            super.insertNewline(sender)
            return
        }
        let line = text.lineRange(for: NSRange(location: selection.location, length: 0))
        let content = MarkdownTextView.contentRange(of: line, in: text)
        guard let match = pattern.firstMatch(in: string, options: [], range: content),
              selection.location >= NSMaxRange(match.range) else {
            super.insertNewline(sender)
            return
        }
        let prefix = text.substring(with: match.range)
        let rest = text.substring(with: NSRange(location: NSMaxRange(match.range),
                                                length: NSMaxRange(content) - NSMaxRange(match.range)))
        if rest.trimmingCharacters(in: .whitespaces).isEmpty, selection.length == 0 {
            let leading = match.range(at: 1)
            if leading.length > 0 {
                // Nested empty item: move it out one level.
                let cut = min(2, leading.length)
                replace(NSRange(location: leading.location, length: cut), with: "",
                        select: NSRange(location: selection.location - cut, length: 0))
            } else {
                replace(match.range, with: "", select: NSRange(location: match.range.location, length: 0))
            }
            return
        }
        insertText("\n" + MarkdownTextView.nextPrefix(after: prefix), replacementRange: selection)
    }

    override func insertTab(_ sender: Any?) {
        guard let line = listLine() else {
            super.insertTab(sender)
            return
        }
        let selection = selectedRange()
        replace(NSRange(location: line.location, length: 0), with: "  ",
                select: NSRange(location: selection.location + 2, length: selection.length))
    }

    override func insertBacktab(_ sender: Any?) {
        guard let line = listLine() else {
            super.insertBacktab(sender)
            return
        }
        let text = string as NSString
        var count = 0
        while count < 2, line.location + count < text.length, text.character(at: line.location + count) == 32 {
            count += 1
        }
        guard count > 0 else { return }
        let selection = selectedRange()
        replace(NSRange(location: line.location, length: count), with: "",
                select: NSRange(location: max(line.location, selection.location - count), length: selection.length))
    }

    static func nextPrefix(after prefix: String) -> String {
        let ns = prefix as NSString
        if let pattern = Patterns.orderedPrefix,
           let match = pattern.firstMatch(in: prefix, options: [], range: NSRange(location: 0, length: ns.length)) {
            let leading = ns.substring(with: match.range(at: 1))
            let number = Int(ns.substring(with: match.range(at: 2))) ?? 0
            let delimiter = ns.substring(with: match.range(at: 3))
            return "\(leading)\(number + 1)\(delimiter) "
        }
        return prefix.replacingOccurrences(of: "[x]", with: "[ ]").replacingOccurrences(of: "[X]", with: "[ ]")
    }

    /// The line the cursor is on, if it's a list item.
    private func listLine() -> NSRange? {
        let text = string as NSString
        let selection = selectedRange()
        guard selection.location != NSNotFound, let pattern = Patterns.listPrefix else { return nil }
        let line = text.lineRange(for: NSRange(location: selection.location, length: 0))
        let content = MarkdownTextView.contentRange(of: line, in: text)
        return pattern.firstMatch(in: string, options: [], range: content) == nil ? nil : line
    }

    // MARK: Formatting commands

    /// Wraps the selection in a marker, or unwraps it if it's already wrapped.
    private func wrapSelection(in marker: String) {
        let text = string as NSString
        let range = selectedRange()
        let size = (marker as NSString).length
        if range.location >= size, NSMaxRange(range) + size <= text.length,
           text.substring(with: NSRange(location: range.location - size, length: size)) == marker,
           text.substring(with: NSRange(location: NSMaxRange(range), length: size)) == marker {
            let outer = NSRange(location: range.location - size, length: range.length + 2 * size)
            replace(outer, with: text.substring(with: range),
                    select: NSRange(location: range.location - size, length: range.length))
            return
        }
        let selected = text.substring(with: range)
        replace(range, with: marker + selected + marker,
                select: NSRange(location: range.location + size, length: range.length))
    }

    private func insertLink() {
        let text = string as NSString
        let range = selectedRange()
        let label = range.length > 0 ? text.substring(with: range) : "link"
        let labelLength = (label as NSString).length
        // Selects "https://" so you can paste or type the address over it.
        replace(range, with: "[\(label)](https://)", select: NSRange(location: range.location + labelLength + 3, length: 8))
    }

    /// Turns the current line into a checklist item, or back into plain text.
    private func toggleChecklist() {
        let text = string as NSString
        let selection = selectedRange()
        let line = text.lineRange(for: NSRange(location: selection.location, length: 0))
        let content = MarkdownTextView.contentRange(of: line, in: text)
        let source = text as String
        if let match = Patterns.checklist?.firstMatch(in: source, options: [], range: content) {
            let start = match.range(at: 2).location
            var end = NSMaxRange(match.range)
            if end < NSMaxRange(content), text.character(at: end) == 32 { end += 1 }
            let removed = end - start
            replace(NSRange(location: start, length: removed), with: "",
                    select: NSRange(location: max(start, selection.location - removed), length: 0))
        } else if let match = Patterns.bullet?.firstMatch(in: source, options: [], range: content) {
            replace(NSRange(location: NSMaxRange(match.range), length: 0), with: "[ ] ",
                    select: NSRange(location: selection.location + 4, length: 0))
        } else {
            var start = content.location
            while start < NSMaxRange(content), text.character(at: start) == 32 || text.character(at: start) == 9 {
                start += 1
            }
            replace(NSRange(location: start, length: 0), with: "- [ ] ",
                    select: NSRange(location: selection.location + 6, length: 0))
        }
    }

    /// An undoable edit made by the editor itself.
    private func replace(_ range: NSRange, with replacement: String, select selection: NSRange? = nil) {
        guard shouldChangeText(in: range, replacementString: replacement) else { return }
        textStorage?.replaceCharacters(in: range, with: replacement)
        didChangeText()
        if let selection {
            setSelectedRange(selection)
        }
    }
}

// MARK: - Hiding and drawing

/// Hides markdown symbols (marked `.mdHidden`) by giving their glyphs no width.
final class GlyphHider: NSObject, NSLayoutManagerDelegate {
    static let shared = GlyphHider()

    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes charIndexes: UnsafePointer<Int>,
                       font aFont: NSFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        guard let storage = layoutManager.textStorage else { return 0 }
        let count = glyphRange.length
        var properties = [NSLayoutManager.GlyphProperty](repeating: [], count: count)
        var hidesAny = false
        for i in 0..<count {
            properties[i] = props[i]
            let index = charIndexes[i]
            if index < storage.length, storage.attribute(.mdHidden, at: index, effectiveRange: nil) != nil {
                properties[i] = .null
                hidesAny = true
            }
        }
        guard hidesAny else { return 0 }
        properties.withUnsafeBufferPointer { buffer in
            if let base = buffer.baseAddress {
                layoutManager.setGlyphs(glyphs, properties: base, characterIndexes: charIndexes,
                                        font: aFont, forGlyphRange: glyphRange)
            }
        }
        return count
    }
}

/// Draws checkboxes, bullets, dividers and quote bars in place of their markdown symbols.
final class MarkdownLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage else { return }
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(.mdQuote, in: characters, options: []) { value, range, _ in
            guard value != nil else { return }
            let glyphs = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            self.enumerateLineFragments(forGlyphRange: glyphs) { lineRect, _, _, _, _ in
                let bar = NSRect(x: origin.x + lineRect.minX, y: origin.y + lineRect.minY + 1,
                                 width: 3, height: max(0, lineRect.height - 2))
                NSColor.tertiaryLabelColor.setFill()
                NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttributes(in: characters, options: []) { attributes, range, _ in
            if let checked = attributes[.mdCheckbox] as? Bool {
                self.drawCheckbox(checked: checked, in: self.rect(for: range, in: container, origin: origin))
            } else if attributes[.mdBullet] != nil {
                self.drawBullet(in: self.rect(for: range, in: container, origin: origin))
            } else if attributes[.mdRule] != nil {
                let line = self.rect(for: range, in: container, origin: origin)
                self.drawRule(y: line.midY, from: origin.x + container.lineFragmentPadding,
                              to: origin.x + container.size.width - container.lineFragmentPadding)
            }
        }
    }

    private func rect(for characters: NSRange, in container: NSTextContainer, origin: NSPoint) -> NSRect {
        let glyphs = glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
        return boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
    }

    private func drawCheckbox(checked: Bool, in rect: NSRect) {
        let side = min(13, max(8, rect.height - 3))
        let box = NSRect(x: rect.minX + max(0, (rect.width - side) / 2), y: rect.midY - side / 2,
                         width: side, height: side)
        let shape = NSBezierPath(roundedRect: box, xRadius: 3.5, yRadius: 3.5)
        if checked {
            EditorStyle.accent.setFill()
            shape.fill()
            // The text view is flipped, so y grows downward.
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: box.minX + side * 0.24, y: box.midY))
            tick.line(to: NSPoint(x: box.minX + side * 0.43, y: box.maxY - side * 0.26))
            tick.line(to: NSPoint(x: box.maxX - side * 0.22, y: box.minY + side * 0.27))
            tick.lineWidth = 1.7
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            NSColor.white.setStroke()
            tick.stroke()
        } else {
            shape.lineWidth = 1.2
            NSColor.secondaryLabelColor.setStroke()
            shape.stroke()
        }
    }

    private func drawBullet(in rect: NSRect) {
        let size: CGFloat = 5
        let dot = NSRect(x: rect.midX - size / 2, y: rect.midY - size / 2, width: size, height: size)
        NSColor.secondaryLabelColor.setFill()
        NSBezierPath(ovalIn: dot).fill()
    }

    private func drawRule(y: CGFloat, from start: CGFloat, to end: CGFloat) {
        let line = NSBezierPath()
        line.move(to: NSPoint(x: start, y: y))
        line.line(to: NSPoint(x: end, y: y))
        line.lineWidth = 1
        NSColor.separatorColor.setStroke()
        line.stroke()
    }
}
