import AppKit

extension NSAttributedString.Key {
    /// Marks Markdown punctuation that should occupy no glyph space while the
    /// plain-text source remains untouched.
    static let notyHidden = NSAttributedString.Key("notyHidden")
}

/// Accumulates TextKit character edits until it is safe to style them.
/// Marked-text composition deliberately leaves the pending ranges untouched.
struct EditorEditAccumulator {
    private(set) var pending: [NSRange] = []

    var hasPendingEdits: Bool { !pending.isEmpty }

    mutating func record(_ range: NSRange) {
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0 else { return }
        pending.append(range)
    }

    mutating func consume(in text: NSString, hasMarkedText: Bool) -> [NSRange] {
        guard !hasMarkedText, !pending.isEmpty else { return [] }
        let edits = pending
        pending.removeAll(keepingCapacity: true)
        return EditorStyleEngine.affectedLineRanges(for: edits, in: text)
    }

    mutating func clear() {
        pending.removeAll(keepingCapacity: true)
    }
}

/// Applies note attributes without owning editor state. Every normal edit is
/// planned as one or more complete-line ranges; full-document work is reserved
/// for initial content and explicit configuration changes.
enum EditorStyleEngine {
    typealias FontProvider = (CGFloat) -> NSFont
    typealias CompletedTaskPredicate = (String) -> Bool

    private static let heading = try! NSRegularExpression(
        pattern: "^(#{1,6}[ \\t]+)(.+)$", options: [.anchorsMatchLines])
    private static let bold = try! NSRegularExpression(
        pattern: "(\\*\\*|__)(?=\\S)(.+?)(?<=\\S)\\1")
    private static let italic = try! NSRegularExpression(
        pattern: "(?<![\\*_])([\\*_])(?=[^\\*_\\s])(.+?)(?<=[^\\*_\\s])\\1(?![\\*_])")
    private static let code = try! NSRegularExpression(pattern: "`([^`\\n]+)`")
    private static let struck = try! NSRegularExpression(
        pattern: "~~(?=\\S)(.+?)(?<=\\S)~~")
    /// `==highlight==`, as Obsidian, Bear and iA Writer write it. A run of
    /// equals signs on its own (a setext underline, `a === b`) is not one.
    private static let highlight = try! NSRegularExpression(
        pattern: "(?<!=)==(?=[^\\s=])(.+?)(?<=[^\\s=])==(?!=)")
    private static let quote = try! NSRegularExpression(
        pattern: "^(>[ \\t]?)(.*)$", options: [.anchorsMatchLines])
    private static let bullet = try! NSRegularExpression(
        pattern: "^[ \\t]*([-*+])[ \\t]+", options: [.anchorsMatchLines])
    private static let link = try! NSRegularExpression(
        pattern: "\\[([^\\]\\n]+)\\]\\(([^)\\s]+)\\)")

    /// A note is ordinary text, and text can carry any scheme somebody typed or
    /// imported. Only these three are ever made clickable — the rest are styled
    /// and inert, so a note can never become a launcher for something else.
    private static let openableSchemes: Set<String> = ["http", "https", "mailto"]

    /// The destination of a Markdown link, or nil if it is not one of ours.
    static func openableURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              openableSchemes.contains(scheme) else { return nil }
        return url
    }

    /// The complete line containing a UTF-16 location. At EOF after a trailing
    /// newline this correctly returns the zero-length final line.
    static func lineRange(containing location: Int, in text: NSString) -> NSRange {
        let safeLocation = min(max(0, location), text.length)
        return text.lineRange(for: NSRange(location: safeLocation, length: 0))
    }

    /// Expand character edits to complete lines. One character on either side
    /// is included before expansion so inserting/deleting a newline restyles
    /// both paragraphs that changed identity.
    static func affectedLineRanges(for edits: [NSRange], in text: NSString) -> [NSRange] {
        guard !edits.isEmpty else { return [] }
        guard text.length > 0 else { return [NSRange(location: 0, length: 0)] }

        let expanded = edits.compactMap { edit -> NSRange? in
            guard let safe = clamped(edit, to: text.length) else { return nil }
            let lower = max(0, safe.location - 1)
            let upper = min(text.length, safe.location + safe.length + 1)
            return text.lineRange(for: NSRange(location: lower, length: upper - lower))
        }
        return merged(expanded, length: text.length, keepingEmpty: false)
    }

    /// Clamp, sort, and merge only overlapping or adjacent ranges. Distant
    /// caret lines stay disjoint so styling never scans the gap between them.
    static func normalizedStyleRanges(_ ranges: [NSRange], length: Int) -> [NSRange] {
        merged(ranges, length: length, keepingEmpty: false)
    }

    /// Apply base, Markdown, and completed-task attributes to scoped ranges.
    /// The string and selection are never mutated.
    @discardableResult
    static func apply(to textView: NSTextView,
                      ranges: [NSRange],
                      revealing activeLine: NSRange?,
                      ink: NSColor,
                      size: CGFloat,
                      markdownEnabled: Bool,
                      textDirection: NoteTextDirection = .automatic,
                      bodyFont: @escaping FontProvider,
                      isCompletedTask: @escaping CompletedTaskPredicate) -> [NSRange] {
        let font = bodyFont(size)
        let paragraphStyle = adaptiveSpacing(for: font, base: textDirection.paragraphStyle)
        textView.typingAttributes = [.font: font, .foregroundColor: ink,
                                     .paragraphStyle: paragraphStyle]

        guard let storage = textView.textStorage else { return [] }
        var planned = normalizedStyleRanges(ranges, length: storage.length)
        guard !planned.isEmpty else { return [] }
        var blocks: [CodeBlock] = []
        if markdownEnabled, CodeBlocks.involved(planned, in: storage) {
            blocks = CodeBlocks.scan(storage.mutableString)
            planned = CodeBlocks.widen(planned, blocks: blocks, in: storage, ink: ink)
        }
        let palette = blocks.isEmpty ? nil : CodePalette(ink: ink)

        for range in planned {
            // Process disjoint ranges separately. NSTextStorage coalesces edits
            // inside one begin/end pair, which would otherwise invalidate the
            // untouched gap between two distant caret lines.
            storage.beginEditing()
            storage.removeAttribute(.strikethroughStyle, range: range)
            storage.removeAttribute(.obliqueness, range: range)
            storage.removeAttribute(.backgroundColor, range: range)
            storage.removeAttribute(.notyHidden, range: range)
            storage.removeAttribute(.notyCodeBlock, range: range)
            // Both belong to links. Styling is line-scoped, so an attribute left
            // behind when the syntax around it is deleted never gets cleaned up
            // by a later pass — the line would stay underlined and clickable.
            storage.removeAttribute(.underlineStyle, range: range)
            storage.removeAttribute(.link, range: range)
            storage.addAttribute(.foregroundColor, value: ink, range: range)
            storage.addAttribute(.font, value: font, range: range)
            let code = blocks.filter { NSIntersectionRange($0.range, range).length > 0 }
            applyParagraphStyles(to: storage, range: range, direction: textDirection,
                                 bodyFont: font, code: code)

            // Markdown means nothing inside a code block: `**` there is two
            // asterisks. Prose is styled around the blocks, code within them.
            func prose(_ part: NSRange) {
                guard part.length > 0 else { return }
                let fragment = storage.mutableString.substring(with: part)
                if markdownEnabled {
                    markdown(storage, fragment, offset: part.location, ink: ink,
                             size: size, revealing: activeLine, bodyFont: bodyFont)
                }
                styleCompletedTasks(storage, fragment, offset: part.location,
                                    ink: ink, isCompletedTask: isCompletedTask)
            }
            var cursor = range.location
            for block in code {
                let inside = NSIntersectionRange(block.range, range)
                prose(NSRange(location: cursor, length: inside.location - cursor))
                if let palette {
                    styleCode(block, within: inside, in: storage, size: size, palette: palette)
                }
                cursor = NSMaxRange(inside)
            }
            prose(NSRange(location: cursor, length: NSMaxRange(range) - cursor))
            storage.endEditing()

            // Hidden markers require glyph regeneration, but only for the lines
            // whose attributes were actually touched.
            textView.layoutManager?.invalidateGlyphs(forCharacterRange: range,
                                                      changeInLength: 0,
                                                      actualCharacterRange: nil)
            textView.layoutManager?.invalidateLayout(forCharacterRange: range,
                                                      actualCharacterRange: nil)
            textView.layoutManager?.invalidateDisplay(forCharacterRange: range)
        }
        return planned
    }

    /// Apply Automatic independently to every paragraph so mixed-language
    /// notes can contain both English and Arabic/Hebrew paragraphs naturally.
    /// List items also get a hanging indent here, so a wrapped item lines up
    /// under its own text rather than under its bullet (#62).
    private static func applyParagraphStyles(to storage: NSTextStorage,
                                             range: NSRange,
                                             direction: NoteTextDirection,
                                             bodyFont: NSFont,
                                             code: [CodeBlock] = []) {
        let text = storage.mutableString
        let upperBound = NSMaxRange(range)
        var location = range.location
        while location < upperBound {
            let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
            let target = NSIntersectionRange(paragraph, range)
            guard target.length > 0 else { break }
            let isCode = code.contains { NSLocationInRange(paragraph.location, $0.range) }
            let contents = text.substring(with: paragraph)
            let base: NSParagraphStyle
            if isCode {
                // Code reads left to right whatever language the note is in.
                base = NoteTextDirection.leftToRight.paragraphStyle
            } else {
                base = direction == .automatic
                    ? direction.paragraphStyle(for: contents) : direction.paragraphStyle
            }
            let styled = adaptiveSpacing(for: bodyFont, base: base,
                                         hanging: isCode ? 0 : hangingIndent(for: contents, font: bodyFont))
            storage.addAttribute(.paragraphStyle,
                                 value: styled,
                                 range: target)
            location = NSMaxRange(target)
        }
    }

    /// A bullet, number or checkbox and the space after it, with any
    /// indentation before — everything a wrapped line should clear.
    private static let listLead = try! NSRegularExpression(
        pattern: "^[ \\t]*(?:[-*+](?:[ \\t]+\\[[ xX]\\])?|(?:\\d+\\.)*\\d+[.)]|[\u{2610}\u{2611}])[ \\t]+")

    private static var leadWidths: [String: CGFloat] = [:]

    /// How far a list item's wrapped lines are indented: the width of its
    /// marker, measured in the font it is drawn in. Zero for anything else.
    static func hangingIndent(for paragraph: String, font: NSFont) -> CGFloat {
        let ns = paragraph as NSString
        // Most paragraphs are prose; one character rules them out before the
        // expression runs.
        guard let first = paragraph.first(where: { $0 != " " && $0 != "\t" }),
              "-*+☐☑".contains(first) || first.isASCII && first.isNumber else { return 0 }
        guard let match = listLead.firstMatch(
            in: paragraph, range: NSRange(location: 0, length: min(ns.length, 256))) else { return 0 }
        let lead = ns.substring(with: match.range)
        let key = "\(font.fontName)|\(font.pointSize)|\(lead)"
        if let known = leadWidths[key] { return known }
        let measured = NSAttributedString(string: lead, attributes: [.font: font]).size().width
        // A pathologically deep indent must not leave wrapped lines no room.
        let width = min(measured, font.pointSize * 12)
        if leadWidths.count > 512 { leadWidths.removeAll() }
        leadWidths[key] = width
        return width
    }

    private static func adaptiveSpacing(for font: NSFont, base: NSParagraphStyle,
                                        hanging: CGFloat = 0) -> NSParagraphStyle {
        let style = (base.mutableCopy() as! NSMutableParagraphStyle)
        style.headIndent = hanging
        // Proportional line spacing: gentle for standard Latin metrics,
        // slightly more for tall fonts (CJK, high-ascender scripts).
        let ratio = (font.ascender - font.descender) / font.pointSize
        let spacing: CGFloat
        if ratio > 1.3 {
            // CJK and tall-metric fonts need more breathing room.
            spacing = font.pointSize * 0.18
        } else {
            spacing = font.pointSize * 0.1
        }
        style.lineSpacing = spacing
        return style
    }

    /// The only characters any of the expressions below can match on. A link
    /// needs its opening bracket, and nothing else in a URL is Markdown at all —
    /// leaving `[` out here silently switched links off.
    private static let markdownChars = CharacterSet(charactersIn: "*_`~#>-+[=")

    private static func markdown(_ storage: NSTextStorage, _ fragment: String,
                                 offset: Int, ink: NSColor, size: CGFloat,
                                 revealing activeLine: NSRange?,
                                 bodyFont: @escaping FontProvider) {
        let local = fragment as NSString
        let full = NSRange(location: 0, length: local.length)
        // Seven regex passes over the fragment. Most lines carry no Markdown at
        // all, and one scan for the punctuation that could possibly match is far
        // cheaper than finding that out seven times.
        guard local.rangeOfCharacter(from: markdownChars).location != NSNotFound else { return }
        let faint = ink.withAlphaComponent(0.32)

        func global(_ range: NSRange) -> NSRange {
            NSRange(location: offset + range.location, length: range.length)
        }

        /// Punctuation is hidden unless it intersects the active caret line.
        func dim(_ localRange: NSRange) {
            let range = global(localRange)
            if let activeLine,
               NSIntersectionRange(range, activeLine).length > 0 || (activeLine.location >= range.location && activeLine.location <= NSMaxRange(range)) {
                storage.addAttribute(.foregroundColor, value: faint, range: range)
            } else {
                storage.addAttribute(.notyHidden, value: true, range: range)
                storage.addAttribute(.foregroundColor, value: faint, range: range)
            }
        }

        func each(_ expression: NSRegularExpression,
                  _ body: @escaping (NSTextCheckingResult) -> Void) {
            expression.enumerateMatches(in: fragment, range: full) { match, _, _ in
                if let match { body(match) }
            }
        }

        // Image tokens NEVER reveal on the caret line — a note should read as
        // a note, not as markup. They hide whole and are drawn as overlays by
        // NoteImages; deleting at one removes the image outright. Styled first
        // because `![image](noty-img://…)` also matches the link pattern below.
        let imageTokens = ImageStore.tokens(in: fragment)
        for token in imageTokens {
            let range = global(token.range)
            storage.addAttribute(.notyHidden, value: true, range: range)
            storage.addAttribute(.foregroundColor, value: faint, range: range)
        }

        each(heading) { match in
            let rawLeader = local.substring(with: match.range(at: 1))
            let level = rawLeader.filter { $0 == "#" }.count
            let bump = max(1.5, 7 - CGFloat(level) * 1.1)
            storage.addAttribute(.font, value: heavier(size + bump, bodyFont: bodyFont),
                                 range: global(match.range))
            dim(match.range(at: 1))
        }
        // [label](url) — the label is what stays; the brackets and the URL go the
        // way of every other marker.
        each(link) { match in
            // Image tokens were claimed above; the link pattern matches them too.
            guard !imageTokens.contains(where: {
                NSIntersectionRange($0.range, match.range).length > 0
            }) else { return }
            let label = match.range(at: 1)
            storage.addAttribute(.underlineStyle,
                                 value: NSUnderlineStyle.single.rawValue, range: global(label))
            if let url = openableURL(local.substring(with: match.range(at: 2))) {
                storage.addAttribute(.link, value: url, range: global(label))
            }
            dim(NSRange(location: match.range.location, length: 1))
            dim(NSRange(location: label.upperBound,
                        length: match.range.upperBound - label.upperBound))
        }
        each(bold) { match in
            storage.addAttribute(.font, value: heavier(size, bodyFont: bodyFont),
                                 range: global(match.range(at: 2)))
            dim(NSRange(location: match.range.location, length: 2))
            dim(NSRange(location: match.range.upperBound - 2, length: 2))
        }
        each(italic) { match in
            storage.addAttribute(.obliqueness, value: 0.2,
                                 range: global(match.range(at: 2)))
            dim(NSRange(location: match.range.location, length: 1))
            dim(NSRange(location: match.range.upperBound - 1, length: 1))
        }
        each(code) { match in
            storage.addAttribute(.font,
                                 value: NSFont.monospacedSystemFont(ofSize: size - 0.5,
                                                                    weight: .regular),
                                 range: global(match.range(at: 1)))
            storage.addAttribute(.backgroundColor, value: ink.withAlphaComponent(0.07),
                                 range: global(match.range(at: 1)))
            dim(NSRange(location: match.range.location, length: 1))
            dim(NSRange(location: match.range.upperBound - 1, length: 1))
        }
        each(struck) { match in
            storage.addAttribute(.strikethroughStyle,
                                 value: NSUnderlineStyle.single.rawValue,
                                 range: global(match.range(at: 1)))
            dim(NSRange(location: match.range.location, length: 2))
            dim(NSRange(location: match.range.upperBound - 2, length: 2))
        }
        each(highlight) { match in
            storage.addAttribute(.backgroundColor, value: highlightFill(ink: ink),
                                 range: global(match.range(at: 1)))
            dim(NSRange(location: match.range.location, length: 2))
            dim(NSRange(location: match.range.upperBound - 2, length: 2))
        }
        each(quote) { match in
            storage.addAttribute(.foregroundColor, value: ink.withAlphaComponent(0.62),
                                 range: global(match.range))
            storage.addAttribute(.obliqueness, value: 0.15,
                                 range: global(match.range(at: 2)))
            dim(match.range(at: 1))
        }
        each(bullet) { match in
            storage.addAttribute(.foregroundColor, value: ink.withAlphaComponent(0.5),
                                 range: global(match.range(at: 1)))
        }
    }

    /// A fenced block: monospace throughout, faint fences, coloured code. The
    /// panel behind it is drawn by HidingLayoutManager from the tag.
    ///
    /// `range` may be only part of the block — the lines an edit touched. The
    /// block is tokenised whole, since a comment or string can start above
    /// them, but only those lines are written, and they keep the tag the rest
    /// of the block already carries so it stays one block.
    private static func styleCode(_ block: CodeBlock, within range: NSRange,
                                  in storage: NSTextStorage, size: CGFloat,
                                  palette: CodePalette) {
        let mono = NSFont.monospacedSystemFont(ofSize: size - 0.5, weight: .regular)
        storage.addAttribute(.font, value: mono, range: range)
        var tag: CodeBlockTag?
        if range != block.range {
            let elsewhere = range.location > block.range.location ? block.range.location : NSMaxRange(range)
            tag = storage.attribute(.notyCodeBlock, at: elsewhere, effectiveRange: nil) as? CodeBlockTag
        }
        if tag?.language != block.language { tag = nil }
        storage.addAttribute(.notyCodeBlock,
                             value: tag ?? CodeBlockTag(language: block.language, fill: palette.fill),
                             range: range)
        let body = NSIntersectionRange(block.body, range)
        let fences = [NSRange(location: range.location, length: max(0, block.body.location - range.location)),
                      NSRange(location: NSMaxRange(block.body),
                              length: max(0, NSMaxRange(range) - NSMaxRange(block.body)))]
        for fence in fences where fence.length > 0 {
            storage.addAttribute(.foregroundColor, value: palette.fence, range: fence)
        }
        guard body.length > 0, let grammar = CodeHighlighter.grammar(for: block.language) else { return }
        let strong = NSFont.monospacedSystemFont(ofSize: size - 0.5, weight: .semibold)
        for token in CodeHighlighter.tokens(in: storage.mutableString, range: block.body, grammar: grammar) {
            let part = NSIntersectionRange(token.range, body)
            guard part.length > 0 else { continue }
            if token.kind == .keyword {
                storage.addAttributes([.foregroundColor: palette.keyword, .font: strong], range: part)
            } else {
                storage.addAttribute(.foregroundColor, value: palette.color(for: token.kind), range: part)
            }
        }
    }

    private static func styleCompletedTasks(_ storage: NSTextStorage, _ fragment: String,
                                            offset: Int, ink: NSColor,
                                            isCompletedTask: @escaping CompletedTaskPredicate) {
        let local = fragment as NSString
        let full = NSRange(location: 0, length: local.length)
        local.enumerateSubstrings(in: full, options: .byLines) { line, range, _, _ in
            guard let line, isCompletedTask(line) else { return }
            let global = NSRange(location: offset + range.location, length: range.length)
            storage.addAttribute(.strikethroughStyle,
                                 value: NSUnderlineStyle.single.rawValue, range: global)
            storage.addAttribute(.foregroundColor,
                                 value: ink.withAlphaComponent(0.45), range: global)
        }
    }

    /// A band of the note's own ink. Every paper is a different pastel — a
    /// yellow marker would vanish on Lemon — and the ink is a deep shade of
    /// the paper, so a wash of it reads as a highlighter on all of them.
    static func highlightFill(ink: NSColor) -> NSColor {
        ink.withAlphaComponent(0.17)
    }

    private static func heavier(_ size: CGFloat, bodyFont: FontProvider) -> NSFont {
        let base = bodyFont(size)
        let boldFont = NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask)
        return boldFont != base ? boldFont : NSFont.systemFont(ofSize: size, weight: .semibold)
    }

    private static func clamped(_ range: NSRange, to length: Int) -> NSRange? {
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0 else { return nil }
        let location = min(range.location, length)
        let available = length - location
        return NSRange(location: location, length: min(range.length, available))
    }

    private static func merged(_ ranges: [NSRange], length: Int,
                               keepingEmpty: Bool) -> [NSRange] {
        let safe = ranges.compactMap { clamped($0, to: length) }
            .filter { keepingEmpty || $0.length > 0 }
            .sorted {
                $0.location == $1.location ? $0.length < $1.length : $0.location < $1.location
            }
        guard var current = safe.first else { return [] }

        var result: [NSRange] = []
        for next in safe.dropFirst() {
            if next.location <= current.location + current.length {
                let upper = max(current.location + current.length,
                                next.location + next.length)
                current.length = upper - current.location
            } else {
                result.append(current)
                current = next
            }
        }
        result.append(current)
        return result
    }
}
