import AppKit

/// #61 fenced code blocks, #62 wrapped list items, #63 highlight.
enum CodeBlockTests {
    typealias Check = (Bool, String) -> Void

    static func run(check: Check) {
        testScanner(check)
        testHighlighter(check)
        testCodeIsStyledAndMarkdownIsNot(check)
        testAFenceRestylesTheLinesBelowIt(check)
        testAdjacentBlocksStayApart(check)
        testEditsInsideABlock(check)
        testNotesWithoutFencesStayLocal(check)
        testCodePanelIsDrawn(check)
        testWrappedListItemsHang(check)
        testHighlight(check)
    }

    // MARK: Helpers

    private static func makeView(_ source: String, width: CGFloat = 500) -> TaskTextView {
        let storage = NSTextStorage(string: source)
        let layout = HidingLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        let tv = TaskTextView(frame: NSRect(x: 0, y: 0, width: width, height: 400), textContainer: container)
        tv.isRichText = false
        tv.drawsBackground = false
        return tv
    }

    static let ink = NSColor(srgbRed: 0.23, green: 0.19, blue: 0.03, alpha: 1)

    @discardableResult
    private static func style(_ tv: NSTextView, _ ranges: [NSRange]? = nil,
                              revealing: NSRange? = nil) -> [NSRange] {
        EditorStyleEngine.apply(to: tv,
                                ranges: ranges ?? [NSRange(location: 0, length: (tv.string as NSString).length)],
                                revealing: revealing,
                                ink: ink,
                                size: 13.5,
                                markdownEnabled: true,
                                bodyFont: { NSFont.systemFont(ofSize: $0) },
                                isCompletedTask: { $0.first == "☑" })
    }

    /// Replace characters the way a keystroke would, then restyle only the
    /// lines the edit touched — exactly what the editor's coordinator does.
    private static func edit(_ tv: NSTextView, _ range: NSRange, _ text: String) {
        tv.textStorage!.replaceCharacters(in: range, with: text)
        let touched = NSRange(location: range.location, length: (text as NSString).length)
        let lines = EditorStyleEngine.affectedLineRanges(for: [touched], in: tv.string as NSString)
        style(tv, lines)
    }

    private static func tag(_ tv: NSTextView, at location: Int) -> CodeBlockTag? {
        tv.textStorage!.attribute(.notyCodeBlock, at: location, effectiveRange: nil) as? CodeBlockTag
    }

    private static func isMono(_ tv: NSTextView, at location: Int) -> Bool {
        let font = tv.textStorage!.attribute(.font, at: location, effectiveRange: nil) as? NSFont
        return font?.fontDescriptor.symbolicTraits.contains(.monoSpace) == true
    }

    private static func color(_ tv: NSTextView, at location: Int) -> NSColor? {
        tv.textStorage!.attribute(.foregroundColor, at: location, effectiveRange: nil) as? NSColor
    }

    // MARK: Scanner

    private static func testScanner(_ check: Check) {
        let source = "intro\n```swift\nlet x = 1\n```\nafter" as NSString
        let blocks = CodeBlocks.scan(source)
        check(blocks.count == 1, "one fenced block, got \(blocks.count)")
        if let b = blocks.first {
            check(b.language == "swift", "the info string names the language")
            check(source.substring(with: b.range) == "```swift\nlet x = 1\n```\n",
                  "a block spans its fences: \(source.substring(with: b.range).debugDescription)")
            check(source.substring(with: b.body) == "let x = 1\n", "the body is what lies between")
        }

        let open = CodeBlocks.scan("a\n~~~\ncode\nmore" as NSString)
        check(open.count == 1 && open[0].range.location == 2 && NSMaxRange(open[0].range) == 15,
              "an unclosed fence runs to the end of the note")

        check(CodeBlocks.scan("say ```this``` once\n```inline```" as NSString).isEmpty,
              "backticks inside a line, or a fence whose info holds a backtick, are not fences")
        check(CodeBlocks.scan("    ```\n    code\n    ```" as NSString).isEmpty,
              "four spaces of indentation is not a fence")

        let nested = CodeBlocks.scan("~~~md\n```\ninner\n```\n~~~\nprose" as NSString)
        check(nested.count == 1 && nested[0].language == "md",
              "a backtick fence inside a tilde block is a line of code")

        let infoClose = CodeBlocks.scan("```\na\n```js\nb\n````\nc" as NSString)
        check(infoClose.count == 1 && NSMaxRange(infoClose[0].range) == ("```\na\n```js\nb\n````\n" as NSString).length,
              "a fence with a language does not close a block; a longer bare one does")

        check(CodeBlocks.scan("```\na\n```\n```py\nb\n```" as NSString).map(\.language) == ["", "py"],
              "blocks back to back are two blocks")
    }

    // MARK: Highlighter

    private static func kinds(_ code: String, _ language: String) -> [(String, CodeHighlighter.Kind)] {
        let ns = code as NSString
        guard let grammar = CodeHighlighter.grammar(for: language) else { return [] }
        return CodeHighlighter.tokens(in: ns, range: NSRange(location: 0, length: ns.length), grammar: grammar)
            .map { (ns.substring(with: $0.range), $0.kind) }
    }

    private static func testHighlighter(_ check: Check) {
        let swift = kinds("let name: String = \"hi // not\" // note\nreturn 42", "swift")
        check(swift.contains { $0 == ("let", .keyword) }, "let is a Swift keyword")
        check(swift.contains { $0 == ("String", .type) }, "a capitalised name is a type")
        check(swift.contains { $0 == ("\"hi // not\"", .string) }, "a string runs to its closing quote")
        check(swift.contains { $0 == ("// note", .comment) }, "a comment runs to the end of the line")
        check(swift.contains { $0 == ("42", .number) }, "numbers are numbers")
        check(!swift.contains { $0.0 == "name" }, "an ordinary identifier is left alone")

        let python = kinds("def f():\n    \"\"\"two\n    lines\"\"\"\n    return None  # done", "py")
        check(python.contains { $0 == ("\"\"\"two\n    lines\"\"\"", .string) },
              "a Python docstring spans lines")
        check(python.contains { $0 == ("None", .keyword) } && python.contains { $0 == ("# done", .comment) },
              "aliases resolve to their language")

        let shell = kinds("echo $# ${#items} \"$HOME\" # real", "bash")
        check(shell.filter { $0.1 == .comment }.map(\.0) == ["# real"],
              "in a shell, # only starts a comment at the start of a word: \(shell)")

        let html = kinds("<p class=\"x\">don't</p><!-- c -->", "html")
        check(html.contains { $0 == ("p", .keyword) } && html.contains { $0 == ("\"x\"", .string) },
              "tag names and attribute values are coloured")
        check(!html.contains { $0.0.hasPrefix("'") }, "an apostrophe in running text is not a string")
        check(html.contains { $0 == ("<!-- c -->", .comment) }, "markup comments are comments")

        check(kinds("SELECT id FROM t", "sql").filter { $0.1 == .keyword }.count == 2,
              "SQL keywords match in any case")
        check(CodeHighlighter.grammar(for: "") == nil && CodeHighlighter.grammar(for: "text") == nil,
              "a block with no language, or prose, is not coloured")
        check(CodeHighlighter.grammar(for: "elixir") != nil, "an unknown language still gets the basics")
    }

    // MARK: Styling

    private static func testCodeIsStyledAndMarkdownIsNot(_ check: Check) {
        let source = "**bold**\n```swift\nlet a = \"s\" // **not bold**\n```\n**bold**"
        let tv = makeView(source)
        style(tv)
        let ns = source as NSString
        let storage = tv.textStorage!
        let palette = CodePalette(ink: ink)

        let let_ = ns.range(of: "let").location
        check(tag(tv, at: let_)?.language == "swift", "code carries its block's tag")
        check(isMono(tv, at: let_), "code is set in monospace")
        check(color(tv, at: let_) == palette.keyword, "keywords take the keyword colour")
        check(color(tv, at: ns.range(of: "\"s\"").location) == palette.string, "strings take the string colour")
        check(isMono(tv, at: 0 + ns.range(of: "```swift").location), "fences are monospace too")
        check(color(tv, at: ns.range(of: "```swift").location) == palette.fence, "fences are faint")

        let inner = ns.range(of: "**not bold**")
        check(storage.attribute(.notyHidden, at: inner.location, effectiveRange: nil) == nil,
              "Markdown markers inside code are not hidden")
        let firstBold = storage.attribute(.notyHidden, at: 0, effectiveRange: nil) != nil
        let lastBold = storage.attribute(.notyHidden, at: ns.range(of: "**bold**", options: .backwards).location,
                                         effectiveRange: nil) != nil
        check(firstBold && lastBold, "prose around the block is still Markdown")
        check(tag(tv, at: 0) == nil && tag(tv, at: ns.length - 1) == nil, "prose carries no code tag")

        let paragraph = storage.attribute(.paragraphStyle, at: let_, effectiveRange: nil) as? NSParagraphStyle
        check(paragraph?.baseWritingDirection == .leftToRight, "code reads left to right")
    }

    private static func testAFenceRestylesTheLinesBelowIt(_ check: Check) {
        let source = "top\n**one**\n**two**\nend"
        let tv = makeView(source)
        style(tv)
        let storage = tv.textStorage!

        // Type an opening fence on the first line: everything below becomes
        // code, although only the first line was edited.
        edit(tv, NSRange(location: 0, length: 3), "```")
        var ns = tv.string as NSString
        let two = ns.range(of: "**two**").location
        check(tag(tv, at: two) != nil && isMono(tv, at: two),
              "an opening fence turns every line below it into code")
        check(storage.attribute(.notyHidden, at: two, effectiveRange: nil) == nil,
              "lines that became code lose their Markdown styling")

        // A language on the fence recolours the block.
        edit(tv, NSRange(location: 3, length: 0), "python")
        ns = tv.string as NSString
        check(tag(tv, at: ns.range(of: "end").location)?.language == "python",
              "changing the fence's language retags the whole block")

        // Close it after **one**: **two** is prose again.
        let afterOne = NSMaxRange(ns.lineRange(for: ns.range(of: "**one**")))
        edit(tv, NSRange(location: afterOne, length: 0), "```\n")
        ns = tv.string as NSString
        let twoAgain = ns.range(of: "**two**").location
        check(tag(tv, at: twoAgain) == nil && !isMono(tv, at: twoAgain),
              "a closing fence gives the lines after it back to prose")
        check(storage.attribute(.notyHidden, at: twoAgain, effectiveRange: nil) != nil,
              "and they are Markdown again")

        // Delete the opening fence: the old body is prose; the old closing
        // fence now opens a block that runs to the end.
        edit(tv, ns.lineRange(for: NSRange(location: 0, length: 0)), "")
        ns = tv.string as NSString
        let one = ns.range(of: "**one**").location
        check(tag(tv, at: one) == nil && !isMono(tv, at: one),
              "deleting an opening fence releases the lines it held")
        check(tag(tv, at: ns.range(of: "end").location) != nil,
              "the fence left behind opens a block of its own")
    }

    /// Typing in a block restyles the lines typed on, not the block — unless
    /// the edit opens or closes a comment or string that runs on below.
    private static func testEditsInsideABlock(_ check: Check) {
        let body = (1...60).map { "let v\($0) = \"s\" // c" }.joined(separator: "\n")
        let source = "intro\n```swift\n" + body + "\n```\noutro"
        let tv = makeView(source)
        style(tv)
        var ns = tv.string as NSString
        let palette = CodePalette(ink: ink)
        let original = tag(tv, at: ns.range(of: "let v1 ").location)

        // An ordinary keystroke on line 30.
        let line30 = ns.lineRange(for: ns.range(of: "let v30 "))
        tv.textStorage!.replaceCharacters(in: NSRange(location: line30.location + 4, length: 0), with: "x")
        let applied = style(tv, EditorStyleEngine.affectedLineRanges(
            for: [NSRange(location: line30.location + 4, length: 1)], in: tv.string as NSString))
        let styled = applied.reduce(0) { $0 + $1.length }
        check(styled < line30.length * 4, "a keystroke in a block restyles its own lines, not the block (\(styled))")
        ns = tv.string as NSString
        let first = tag(tv, at: ns.range(of: "let v1 ").location)
        let last = tag(tv, at: ns.range(of: "let v60 ").location)
        let edited = tag(tv, at: ns.range(of: "let xv30").location)
        check(first === original && last === original && edited === original,
              "an edited line keeps its block's tag, so the block stays one block")
        check(color(tv, at: ns.range(of: "let xv30").location) == palette.keyword,
              "the edited line is coloured")

        // Open a comment on line 40: everything below turns to comment.
        let line40 = ns.lineRange(for: ns.range(of: "let v40 "))
        edit(tv, NSRange(location: line40.location, length: 0), "/* ")
        ns = tv.string as NSString
        check(color(tv, at: ns.range(of: "let v55 ").location) == palette.comment,
              "opening a block comment recolours the lines below it")
        check(color(tv, at: ns.range(of: "let v20 ").location) == palette.keyword,
              "and leaves the lines above alone")

        // Close it on line 45: what follows is code again.
        let line45 = ns.lineRange(for: ns.range(of: "let v45 "))
        edit(tv, NSRange(location: NSMaxRange(line45) - 1, length: 0), " */")
        ns = tv.string as NSString
        check(color(tv, at: ns.range(of: "let v55 ").location) == palette.keyword,
              "closing it gives the lines after it their colours back")
        check(color(tv, at: ns.range(of: "let v42 ").location) == palette.comment,
              "while the lines inside stay comment")
        check(tag(tv, at: ns.range(of: "let v1 ").location) === tag(tv, at: ns.range(of: "let v60 ").location),
              "and the block is still one block")
    }

    private static func testAdjacentBlocksStayApart(_ check: Check) {
        let source = "```\na\n```\n```\nb\n```\n"
        let tv = makeView(source)
        style(tv)
        let ns = source as NSString
        let first = tag(tv, at: ns.range(of: "a").location)
        let second = tag(tv, at: ns.range(of: "b").location)
        check(first != nil && second != nil && first !== second,
              "two blocks back to back keep two tags, so each gets its own panel")
    }

    private static func testNotesWithoutFencesStayLocal(_ check: Check) {
        let line = "a line of ordinary note text with **bold**\n"
        let source = String(repeating: line, count: 2_000)
        let tv = makeView(source)
        style(tv)
        let middle = (source as NSString).lineRange(for: NSRange(location: (source as NSString).length / 2, length: 0))
        let applied = style(tv, [middle])
        check(applied == [middle], "without fences, styling stays on the edited line")

        // A note with a block far below still styles one line for an edit
        // outside it.
        let fenced = makeView(source + "```\ncode\n```\n")
        style(fenced)
        check(style(fenced, [middle]) == [middle],
              "an edit outside a block does not restyle the block")
    }

    private static func testCodePanelIsDrawn(_ check: Check) {
        let source = "prose\n```\ncode\n```\nprose"
        let tv = makeView(source, width: 300)
        style(tv)
        tv.layoutManager!.ensureLayout(for: tv.textContainer!)
        guard let rep = tv.bitmapImageRepForCachingDisplay(in: tv.bounds) else {
            check(false, "could not render the text view"); return
        }
        tv.cacheDisplay(in: tv.bounds, to: rep)
        let lm = tv.layoutManager!
        let ns = source as NSString
        func alpha(atCharacter location: Int) -> CGFloat {
            let glyph = lm.glyphIndexForCharacter(at: location)
            let line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let origin = tv.textContainerOrigin
            // Bitmap rows run top-down like the flipped text view, in pixels.
            let scale = CGFloat(rep.pixelsWide) / tv.bounds.width
            let x = Int((origin.x + line.minX + 3) * scale)
            let y = Int((origin.y + line.midY) * scale)
            return rep.colorAt(x: x, y: y)?.alphaComponent ?? 0
        }
        check(alpha(atCharacter: ns.range(of: "code").location) > 0, "a code block has a panel behind it")
        check(alpha(atCharacter: 0) == 0, "prose has none")
    }

    // MARK: #62

    private static func testWrappedListItemsHang(_ check: Check) {
        let font = NSFont.systemFont(ofSize: 13.5)
        check(EditorStyleEngine.hangingIndent(for: "plain words", font: font) == 0, "prose does not hang")
        let bullet = EditorStyleEngine.hangingIndent(for: "- item", font: font)
        check(bullet > 0, "a bullet hangs")
        check(EditorStyleEngine.hangingIndent(for: "    - item", font: font) > bullet,
              "a nested bullet hangs further")
        check(EditorStyleEngine.hangingIndent(for: "-item", font: font) == 0, "no space, no list")

        let words = String(repeating: "wrapping words ", count: 12)
        for lead in ["- ", "  * ", "12. ", "1.2) ", "☐ ", "☑ "] {
            let source = lead + words
            let tv = makeView(source, width: 180)
            style(tv)
            let lm = tv.layoutManager!
            lm.ensureLayout(for: tv.textContainer!)
            func x(_ glyph: Int) -> CGFloat {
                lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minX + lm.location(forGlyphAt: glyph).x
            }
            var firstLine = NSRange()
            _ = lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: &firstLine)
            let content = lm.glyphIndexForCharacter(at: (lead as NSString).length)
            check(NSMaxRange(firstLine) < lm.numberOfGlyphs, "precondition: \(lead.debugDescription) wraps")
            check(abs(x(NSMaxRange(firstLine)) - x(content)) < 0.75,
                  "a wrapped \(lead.debugDescription) line starts under the item's text: \(x(NSMaxRange(firstLine))) vs \(x(content))")
        }

        let code = makeView("```\n- " + words + "\n```", width: 180)
        style(code)
        let style = code.textStorage!.attribute(.paragraphStyle, at: 5, effectiveRange: nil) as? NSParagraphStyle
        check(style?.headIndent == 0, "a list-looking line inside code does not hang")
    }

    // MARK: #63

    private static func testHighlight(_ check: Check) {
        let edit = NoteFormatting.toggle(.highlight, in: "keep this", selection: NSRange(location: 5, length: 4))!
        let marked = ("keep this" as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        check(marked == "keep ==this==", "highlight wraps in ==: \(marked)")
        let off = NoteFormatting.toggle(.highlight, in: marked, selection: edit.selection)!
        check((marked as NSString).replacingCharacters(in: off.range, with: off.replacement) == "keep this",
              "highlight again unwraps")

        let source = "a ==marked== word\nb === c\n====\nnot ==spaced =="
        let tv = makeView(source)
        style(tv)
        let ns = source as NSString
        let storage = tv.textStorage!
        func background(_ s: String) -> NSColor? {
            storage.attribute(.backgroundColor, at: ns.range(of: s).location, effectiveRange: nil) as? NSColor
        }
        check(background("marked") == EditorStyleEngine.highlightFill(ink: ink), "==text== is highlighted")
        check(storage.attribute(.notyHidden, at: ns.range(of: "==marked").location, effectiveRange: nil) != nil,
              "its markers hide off the caret line")
        check(background("=== c") == nil && background("====") == nil && background("spaced") == nil,
              "equality operators, rules and loose markers are not highlights")
    }
}
