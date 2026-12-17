import SwiftUI
import AppKit

// MARK: - Bridge to the underlying NSTextView (used for ⌘F)

final class EditorBridge: ObservableObject {
    weak var textView: NSTextView?
    @Published var matchCount = 0

    func recount(_ q: String) {
        guard let tv = textView, !q.isEmpty else { matchCount = 0; return }
        let ns = tv.string as NSString
        var count = 0, loc = 0
        while loc < ns.length {
            let r = ns.range(of: q, options: [.caseInsensitive],
                             range: NSRange(location: loc, length: ns.length - loc))
            if r.location == NSNotFound { break }
            count += 1
            loc = r.location + max(1, r.length)
        }
        matchCount = count
    }

    func findNext(_ q: String, forward: Bool = true) {
        guard let tv = textView, !q.isEmpty else { return }
        let ns = tv.string as NSString
        let sel = tv.selectedRange()
        var found: NSRange

        if forward {
            let start = min(ns.length, NSMaxRange(sel))
            found = ns.range(of: q, options: [.caseInsensitive],
                             range: NSRange(location: start, length: ns.length - start))
            if found.location == NSNotFound {
                found = ns.range(of: q, options: [.caseInsensitive])   // wrap
            }
        } else {
            found = ns.range(of: q, options: [.caseInsensitive, .backwards],
                             range: NSRange(location: 0, length: sel.location))
            if found.location == NSNotFound {
                found = ns.range(of: q, options: [.caseInsensitive, .backwards])
            }
        }
        guard found.location != NSNotFound else { return }
        tv.setSelectedRange(found)
        tv.scrollRangeToVisible(found)
        tv.showFindIndicator(for: found)
    }

    /// Turn the caret's line into a task, or strip the checkbox back off it.
    func toggleTaskLine() {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let ns = tv.string as NSString
        let caret = min(tv.selectedRange().location, ns.length)
        let line = ns.lineRange(for: NSRange(location: caret, length: 0))
        let text = ns.substring(with: line)

        let indentRange = (text as NSString).range(of: "^[ \\t]*", options: .regularExpression)
        let indent = indentRange.location != NSNotFound ? (text as NSString).substring(with: indentRange) : ""
        let trimmed = String(text.dropFirst(indent.count))

        if Tasks.isTask(trimmed) {
            let marker = Tasks.marker(of: trimmed)!
            if marker == Tasks.open {
                // Toggle open -> done
                let markerRange = NSRange(location: line.location + indent.count, length: 1)
                guard tv.shouldChangeText(in: markerRange, replacementString: String(Tasks.done)) else { return }
                storage.replaceCharacters(in: markerRange, with: String(Tasks.done))
            } else {
                // Toggle done -> plain text (remove marker + trailing space)
                var length = 1
                if trimmed.count > 1, trimmed[trimmed.index(after: trimmed.startIndex)] == " " {
                    length = 2
                }
                let removeRange = NSRange(location: line.location + indent.count, length: length)
                guard tv.shouldChangeText(in: removeRange, replacementString: "") else { return }
                storage.replaceCharacters(in: removeRange, with: "")
            }
        } else {
            // Plain text -> open task
            let insertRange = NSRange(location: line.location + indent.count, length: 0)
            guard tv.shouldChangeText(in: insertRange, replacementString: Tasks.openPrefix) else { return }
            storage.replaceCharacters(in: insertRange, with: Tasks.openPrefix)
        }
        tv.didChangeText()
    }

    func focusText() {
        guard let tv = textView else { return }
        tv.window?.makeFirstResponder(tv)
    }
}

/// Collapses glyphs carrying `.notyHidden` to nothing. This is the only way to
/// hide characters without deleting them: colouring them clear still leaves
/// their width behind, and the caret still walks through them.
final class HidingLayoutManager: NSLayoutManager {
    override func setGlyphs(_ glyphs: UnsafePointer<CGGlyph>,
                            properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                            characterIndexes charIndexes: UnsafePointer<Int>,
                            font aFont: NSFont,
                            forGlyphRange glyphRange: NSRange) {
        guard let storage = textStorage else {
            super.setGlyphs(glyphs, properties: props, characterIndexes: charIndexes,
                            font: aFont, forGlyphRange: glyphRange)
            return
        }
        var edited = Array(UnsafeBufferPointer(start: props, count: glyphRange.length))
        var changed = false
        for i in 0..<glyphRange.length {
            let ci = charIndexes[i]
            guard ci < storage.length else { continue }
            if storage.attribute(.notyHidden, at: ci, effectiveRange: nil) != nil {
                edited[i] = .null
                changed = true
            }
        }
        guard changed else {
            super.setGlyphs(glyphs, properties: props, characterIndexes: charIndexes,
                            font: aFont, forGlyphRange: glyphRange)
            return
        }
        edited.withUnsafeBufferPointer { buf in
            super.setGlyphs(glyphs, properties: buf.baseAddress!, characterIndexes: charIndexes,
                            font: aFont, forGlyphRange: glyphRange)
        }
    }

    /// The panel behind a fenced code block (#61), full width and under the
    /// selection, which super draws on top.
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        drawCodePanels(forGlyphRange: glyphsToShow, at: origin)
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    }

    private func drawCodePanels(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let storage = textStorage, storage.length > 0, glyphsToShow.length > 0 else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(.notyCodeBlock, in: chars) { value, range, _ in
            guard let tag = value as? CodeBlockTag else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return }
            let first = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let last = lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
            // Exactly the lines being drawn, so a block drawn in two passes
            // never gets its translucent fill painted twice where they meet.
            let area = NSRect(x: first.minX, y: first.minY,
                              width: first.width, height: last.maxY - first.minY)
                .offsetBy(dx: origin.x, dy: origin.y)
            // Round only the block's real ends: one that continues past the
            // lines drawn here gets its corners pushed out of the clip.
            let radius: CGFloat = 5
            var panel = area.insetBy(dx: 1, dy: 0)
            if range.location > 0,
               storage.attribute(.notyCodeBlock, at: range.location - 1, effectiveRange: nil) as? CodeBlockTag === tag {
                panel.origin.y -= radius * 2
                panel.size.height += radius * 2
            }
            if NSMaxRange(range) < storage.length,
               storage.attribute(.notyCodeBlock, at: NSMaxRange(range), effectiveRange: nil) as? CodeBlockTag === tag {
                panel.size.height += radius * 2
            }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: area).addClip()
            tag.fill.setFill()
            NSBezierPath(roundedRect: panel, xRadius: radius, yRadius: radius).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

// MARK: - NSTextView wrapper

/// Text view that treats a leading ☐ / ☑ as a real checkbox: clicking the box
/// toggles it, Return carries the list on, and finished lines get struck through.
final class TaskTextView: NSTextView {
    /// ⌘B, ⌘I, ⇧⌘X and the formatting bar. One replacement of only the lines
    /// touched, through the normal edit path, so autosave sees it and a single
    /// undo reverses it.
    func applyFormatting(_ command: NoteFormatting.Command) {
        guard isEditable, !hasMarkedText(), let storage = textStorage,
              let edit = NoteFormatting.toggle(command, in: string, selection: selectedRange()),
              shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        let viewport = EditorViewport(self)
        defer { viewport?.restore(in: self) }
        storage.replaceCharacters(in: edit.range, with: edit.replacement)
        didChangeText()
        setSelectedRange(edit.selection)
        undoManager?.setActionName(L10n.text("format.undo"))
        window?.makeFirstResponder(self)
    }

    @objc func notyToggleBold(_ sender: Any?) { applyFormatting(.bold) }
    @objc func notyToggleItalic(_ sender: Any?) { applyFormatting(.italic) }
    @objc func notyToggleStrike(_ sender: Any?) { applyFormatting(.strike) }
    @objc func notyToggleHighlight(_ sender: Any?) { applyFormatting(.highlight) }

    override func shouldChangeText(in affectedCharRange: NSRange,
                                   replacementString: String?) -> Bool {
        // Programmatic checkbox/image edits use this entry point directly;
        // AppKit does not consistently gate them on the editor's read-only state.
        guard isEditable else { return false }
        pendingRemoval = nil
        if replacementString?.isEmpty == true, !hasMarkedText(),
           let removal = OrderedListRenumber.removal(deleting: affectedCharRange, in: string as NSString) {
            pendingRemoval = (removal, affectedCharRange.location)
        }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    private var pendingRemoval: (removal: OrderedListRenumber.Removal, location: Int)?

    /// A numbered item that was just deleted closes the gap it left, so 1, 3, 4
    /// reads 1, 2, 3 again, in the same undo step as the deletion.
    override func didChangeText() {
        super.didChangeText()
        guard let pending = pendingRemoval, let storage = textStorage else { return }
        pendingRemoval = nil
        let ns = string as NSString
        guard pending.location <= ns.length else { return }
        let start = pending.removal.wholeLines
            ? pending.location
            : NSMaxRange(ns.lineRange(for: NSRange(location: min(pending.location, max(0, ns.length - 1)), length: 0)))
        guard start < ns.length,
              let tail = OrderedListRenumber.shift(in: ns, from: start, parent: pending.removal.parent,
                                                   threshold: pending.removal.threshold, delta: -1) else { return }
        let range = NSRange(location: start, length: tail.end - start)
        let caret = selectedRange()
        if shouldChangeText(in: range, replacementString: tail.text) {
            storage.replaceCharacters(in: range, with: tail.text)
            didChangeText()
            setSelectedRange(caret)
        }
        pendingRemoval = nil
    }

    /// Owns the image overlays and the line-height delegate for image tokens.
    /// Installed by NoteTextView.makeNSView; kept on the view so the editor
    /// coordinator can refresh it after every style pass.
    var imageOverlays: NoteImageOverlayManager?

    override func deleteBackward(_ sender: Any?) {
        // A range selection means the user deliberately selected content —
        // delete it straight away; the image-object path is for carets only.
        if selectedRange().length == 0, let token = hiddenImageTokenAtDeletionPoint() {
            deleteImageToken(token)
            return
        }
        super.deleteBackward(sender)
    }

    override func insertNewline(_ sender: Any?) {
        if handleListAutoContinuationOnNewline() { return }
        super.insertNewline(sender)
    }

    override func insertTab(_ sender: Any?) {
        if handleTabIndentation(shift: false) { return }
        if shouldChangeText(in: selectedRange(), replacementString: "  ") {
            insertText("  ", replacementRange: selectedRange())
        }
    }

    override func insertBacktab(_ sender: Any?) {
        if handleTabIndentation(shift: true) { return }
        super.insertBacktab(sender)
    }

    private func lineContentRange(for location: Int, in ns: NSString) -> (contentRange: NSRange, contentText: String) {
        var start = 0
        var end = 0
        var contentsEnd = 0
        ns.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
        let range = NSRange(location: start, length: contentsEnd - start)
        return (range, ns.substring(with: range))
    }

    private func handleListAutoContinuationOnNewline() -> Bool {
        // A recognized list command consumes Return even when shouldChangeText
        // returns false: the formatting normalizer may already have applied it.
        // Falling through to super would insert a second newline.
        guard let storage = textStorage else { return false }
        let ns = string as NSString
        let sel = selectedRange()
        guard sel.length == 0 else { return false }

        let (lineRange, lineText) = lineContentRange(for: sel.location, in: ns)

        // 1. Task checklist (☐ / ☑ or - [ ] / - [x])
        let taskPattern = try! NSRegularExpression(pattern: "^([ \\t]*)([\u{2610}\u{2611}]|- \\[([ xX])\\])[ \\t]*(.*)$")
        if let match = taskPattern.firstMatch(in: lineText, range: NSRange(location: 0, length: (lineText as NSString).length)) {
            let indent = (lineText as NSString).substring(with: match.range(at: 1))
            let bodyRange = match.range(at: 4)
            let body = (lineText as NSString).substring(with: bodyRange).trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty {
                // Empty item: pressing Enter clears the task marker and exits list
                let replacement = indent.isEmpty ? "" : indent
                if shouldChangeText(in: lineRange, replacementString: replacement) {
                    storage.replaceCharacters(in: lineRange, with: replacement)
                    didChangeText()
                    setSelectedRange(NSRange(location: lineRange.location + (replacement as NSString).length, length: 0))
                }
                return true
            } else {
                // Continue new empty task item
                let nextPrefix = "\n\(indent)\(Tasks.openPrefix)"
                if shouldChangeText(in: sel, replacementString: nextPrefix) {
                    storage.replaceCharacters(in: sel, with: nextPrefix)
                    didChangeText()
                    setSelectedRange(NSRange(location: sel.location + (nextPrefix as NSString).length, length: 0))
                }
                return true
            }
        }

        // 2. Unordered bullet list (- / * / +)
        let bulletPattern = try! NSRegularExpression(pattern: "^([ \\t]*)([-*+])[ \\t]+(.*)$")
        if let match = bulletPattern.firstMatch(in: lineText, range: NSRange(location: 0, length: (lineText as NSString).length)) {
            let indent = (lineText as NSString).substring(with: match.range(at: 1))
            let bullet = (lineText as NSString).substring(with: match.range(at: 2))
            let body = (lineText as NSString).substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty {
                // Empty bullet item: exit list
                let replacement = indent.isEmpty ? "" : indent
                if shouldChangeText(in: lineRange, replacementString: replacement) {
                    storage.replaceCharacters(in: lineRange, with: replacement)
                    didChangeText()
                    setSelectedRange(NSRange(location: lineRange.location + (replacement as NSString).length, length: 0))
                }
                return true
            } else {
                let nextPrefix = "\n\(indent)\(bullet) "
                if shouldChangeText(in: sel, replacementString: nextPrefix) {
                    storage.replaceCharacters(in: sel, with: nextPrefix)
                    didChangeText()
                    setSelectedRange(NSRange(location: sel.location + (nextPrefix as NSString).length, length: 0))
                }
                return true
            }
        }

        // 3. Ordered / Hierarchical numbered list (e.g. 1. / 1.1 / 1.1.1.)
        let orderedPattern = try! NSRegularExpression(pattern: "^([ \\t]*)((?:\\d+\\.)*\\d+)[.)][ \\t]+(.*)$")
        if let match = orderedPattern.firstMatch(in: lineText, range: NSRange(location: 0, length: (lineText as NSString).length)) {
            let indent = (lineText as NSString).substring(with: match.range(at: 1))
            let rawNumber = (lineText as NSString).substring(with: match.range(at: 2))
            let body = (lineText as NSString).substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawParts = rawNumber.split(separator: ".").compactMap { Int($0) }
            if body.isEmpty, rawParts.count > 1 {
                // Empty sub-item: step out to the next main number (5.3 becomes 6)
                var outer = Array(rawParts.dropLast())
                outer[outer.count - 1] += 1
                let outdent = indent.hasSuffix("\t") ? String(indent.dropLast()) : String(indent.dropLast(min(2, indent.count)))
                let replacement = "\(outdent)\(outer.map(String.init).joined(separator: ".")). "
                var range = lineRange
                var text = replacement
                let tailStart = NSMaxRange(ns.lineRange(for: lineRange))
                if let tail = OrderedListRenumber.shiftFollowing(in: ns, from: tailStart, inserted: outer) {
                    let eol = ns.substring(with: NSRange(location: NSMaxRange(lineRange), length: tailStart - NSMaxRange(lineRange)))
                    range = NSRange(location: lineRange.location, length: tail.end - lineRange.location)
                    text = replacement + eol + tail.text
                }
                if shouldChangeText(in: range, replacementString: text) {
                    storage.replaceCharacters(in: range, with: text)
                    didChangeText()
                    setSelectedRange(NSRange(location: lineRange.location + (replacement as NSString).length, length: 0))
                }
                return true
            }
            if body.isEmpty {
                // Empty ordered item: exit list
                let replacement = indent.isEmpty ? "" : indent
                if shouldChangeText(in: lineRange, replacementString: replacement) {
                    storage.replaceCharacters(in: lineRange, with: replacement)
                    didChangeText()
                    setSelectedRange(NSRange(location: lineRange.location + (replacement as NSString).length, length: 0))
                }
                return true
            } else {
                let nextNumber = incrementNumberSection(rawNumber)
                let nextPrefix = "\n\(indent)\(nextNumber). "
                var range = sel
                var replacement = nextPrefix
                if sel.location >= match.range(at: 3).location + lineRange.location {
                    let tailStart = NSMaxRange(ns.lineRange(for: sel))
                    let inserted = nextNumber.split(separator: ".").compactMap { Int($0) }
                    if let tail = OrderedListRenumber.shiftFollowing(in: ns, from: tailStart, inserted: inserted) {
                        range = NSRange(location: sel.location, length: tail.end - sel.location)
                        replacement = nextPrefix + ns.substring(with: NSRange(location: sel.location, length: tailStart - sel.location)) + tail.text
                    }
                }
                if shouldChangeText(in: range, replacementString: replacement) {
                    storage.replaceCharacters(in: range, with: replacement)
                    didChangeText()
                    setSelectedRange(NSRange(location: sel.location + (nextPrefix as NSString).length, length: 0))
                }
                return true
            }
        }

        return false
    }

    private func incrementNumberSection(_ numberStr: String) -> String {
        var parts = numberStr.split(separator: ".").map(String.init)
        if let last = parts.last, let val = Int(last) {
            parts[parts.count - 1] = String(val + 1)
            return parts.joined(separator: ".")
        }
        return numberStr
    }

    private func previousOrderedListNumber(before location: Int, in ns: NSString) -> (number: String, indent: String)? {
        let pattern = try! NSRegularExpression(pattern: "^([ \\t]*)((?:\\d+\\.)*\\d+)[.)][ \\t]+(.*)$")
        var loc = location
        while loc > 0 {
            let (lineRange, lineText) = lineContentRange(for: loc - 1, in: ns)
            let trimmed = lineText.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                if let match = pattern.firstMatch(in: lineText, range: NSRange(location: 0, length: (lineText as NSString).length)) {
                    let indent = (lineText as NSString).substring(with: match.range(at: 1))
                    let num = (lineText as NSString).substring(with: match.range(at: 2))
                    return (number: num, indent: indent)
                }
                return nil
            }
            loc = lineRange.location
        }
        return nil
    }

    private func handleTabIndentation(shift: Bool) -> Bool {
        guard let storage = textStorage else { return false }
        let ns = string as NSString
        let sel = selectedRange()
        let (lineRange, lineText) = lineContentRange(for: sel.location, in: ns)

        // Check if current line is an ordered list (e.g. "1. " -> "1.1 " on Tab, "1.1 " -> "1. " on Shift+Tab)
        let orderedPattern = try! NSRegularExpression(pattern: "^([ \\t]*)((?:\\d+\\.)*\\d+)([.)])([ \\t]+)(.*)$")
        if let match = orderedPattern.firstMatch(in: lineText, range: NSRange(location: 0, length: (lineText as NSString).length)) {
            let indent = (lineText as NSString).substring(with: match.range(at: 1))
            let numStr = (lineText as NSString).substring(with: match.range(at: 2))
            let delimiter = (lineText as NSString).substring(with: match.range(at: 3))
            let separator = (lineText as NSString).substring(with: match.range(at: 4))
            let rest = (lineText as NSString).substring(with: match.range(at: 5))

            let prev = previousOrderedListNumber(before: lineRange.location, in: ns)
            let currParts = numStr.split(separator: ".").map(String.init)
            let currLevel = currParts.count

            if !shift {
                // Tab: create deeper sub-level (e.g. "2." under "1." becomes "1.1")
                let targetLevel = currLevel + 1
                let newNum: String
                if let prev {
                    let prevParts = prev.number.split(separator: ".").map(String.init)
                    let prevLevel = prevParts.count
                    if targetLevel > prevLevel {
                        var parts = prevParts
                        while parts.count < targetLevel {
                            parts.append("1")
                        }
                        newNum = parts.joined(separator: ".")
                    } else {
                        var prefixParts = Array(prevParts.prefix(targetLevel))
                        if let last = prefixParts.last, let val = Int(last) {
                            prefixParts[prefixParts.count - 1] = String(val + 1)
                        }
                        newNum = prefixParts.joined(separator: ".")
                    }
                } else {
                    newNum = numStr + ".1"
                }

                let newIndent = indent + "  "
                let newLine = "\(newIndent)\(newNum)\(delimiter)\(separator)\(rest)"
                // With no item above to nest under, the rest of the list keeps its numbers.
                var edit = (range: lineRange, text: newLine)
                if let prev, prev.number.split(separator: ".").count >= currLevel {
                    edit = OrderedListRenumber.relevel(in: ns, line: lineRange, newLine: newLine,
                                                       from: currParts.compactMap { Int($0) },
                                                       to: newNum.split(separator: ".").compactMap { Int($0) })
                }
                if shouldChangeText(in: edit.range, replacementString: edit.text) {
                    storage.replaceCharacters(in: edit.range, with: edit.text)
                    didChangeText()
                    let diff = (newLine as NSString).length - lineRange.length
                    setSelectedRange(NSRange(location: max(lineRange.location, sel.location + diff), length: 0))
                    return true
                }
            } else {
                // Shift+Tab: pop out of sub-level (e.g. "1.1" -> "2.", "1.2.1" -> "1.3")
                if currLevel > 1 {
                    let targetLevel = currLevel - 1
                    let newNum: String
                    if let prev {
                        let prevParts = prev.number.split(separator: ".").map(String.init)
                        if prevParts.count >= targetLevel {
                            var prefixParts = Array(prevParts.prefix(targetLevel))
                            if let last = prefixParts.last, let val = Int(last) {
                                prefixParts[prefixParts.count - 1] = String(val + 1)
                            }
                            newNum = prefixParts.joined(separator: ".")
                        } else {
                            var parts = currParts
                            parts.removeLast()
                            newNum = parts.joined(separator: ".")
                        }
                    } else {
                        var parts = currParts
                        parts.removeLast()
                        newNum = parts.joined(separator: ".")
                    }

                    let newIndent: String
                    if indent.hasPrefix("  ") {
                        newIndent = String(indent.dropFirst(2))
                    } else if indent.hasPrefix("\t") {
                        newIndent = String(indent.dropFirst(1))
                    } else if indent.hasPrefix(" ") {
                        newIndent = String(indent.dropFirst(1))
                    } else {
                        newIndent = ""
                    }

                    let newLine = "\(newIndent)\(newNum)\(delimiter)\(separator)\(rest)"
                    let edit = OrderedListRenumber.relevel(in: ns, line: lineRange, newLine: newLine,
                                                           from: currParts.compactMap { Int($0) },
                                                           to: newNum.split(separator: ".").compactMap { Int($0) })
                    if shouldChangeText(in: edit.range, replacementString: edit.text) {
                        storage.replaceCharacters(in: edit.range, with: edit.text)
                        didChangeText()
                        let diff = (newLine as NSString).length - lineRange.length
                        setSelectedRange(NSRange(location: max(lineRange.location, sel.location + diff), length: 0))
                        return true
                    }
                } else if !indent.isEmpty {
                    let newIndent: String
                    let removedCount: Int
                    if indent.hasPrefix("\t") {
                        newIndent = String(indent.dropFirst(1))
                        removedCount = 1
                    } else if indent.hasPrefix("  ") {
                        newIndent = String(indent.dropFirst(2))
                        removedCount = 2
                    } else {
                        newIndent = String(indent.dropFirst(1))
                        removedCount = 1
                    }
                    let newLine = "\(newIndent)\(numStr)\(delimiter)\(separator)\(rest)"
                    if shouldChangeText(in: lineRange, replacementString: newLine) {
                        storage.replaceCharacters(in: lineRange, with: newLine)
                        didChangeText()
                        setSelectedRange(NSRange(location: max(lineRange.location, sel.location - removedCount), length: 0))
                        return true
                    }
                }
            }
        }

        // Bullet list or task item: adjust leading spaces/tabs on Tab / Shift+Tab
        let bulletOrTaskPattern = try! NSRegularExpression(pattern: "^([ \\t]*)([-*+]|[☐☑]|- \\[[ xX]\\])[ \\t]+(.*)$")
        if let match = bulletOrTaskPattern.firstMatch(in: lineText, range: NSRange(location: 0, length: (lineText as NSString).length)) {
            let indent = (lineText as NSString).substring(with: match.range(at: 1))
            let marker = (lineText as NSString).substring(with: match.range(at: 2))
            let rest = (lineText as NSString).substring(with: match.range(at: 3))

            if !shift {
                let newIndent = indent + "  "
                let newLine = "\(newIndent)\(marker) \(rest)"
                if shouldChangeText(in: lineRange, replacementString: newLine) {
                    storage.replaceCharacters(in: lineRange, with: newLine)
                    didChangeText()
                    setSelectedRange(NSRange(location: max(lineRange.location, sel.location + 2), length: 0))
                    return true
                }
            } else if !indent.isEmpty {
                let newIndent: String
                let removedCount: Int
                if indent.hasPrefix("\t") {
                    newIndent = String(indent.dropFirst(1))
                    removedCount = 1
                } else if indent.hasPrefix("  ") {
                    newIndent = String(indent.dropFirst(2))
                    removedCount = 2
                } else {
                    newIndent = String(indent.dropFirst(1))
                    removedCount = 1
                }
                let newLine = "\(newIndent)\(marker) \(rest)"
                if shouldChangeText(in: lineRange, replacementString: newLine) {
                    storage.replaceCharacters(in: lineRange, with: newLine)
                    didChangeText()
                    setSelectedRange(NSRange(location: max(lineRange.location, sel.location - removedCount), length: 0))
                    return true
                }
            }
            return true
        }

        // General text outdent on Shift+Tab
        if shift {
            let leadingPattern = try! NSRegularExpression(pattern: "^([ \\t]+)(.*)$")
            if let match = leadingPattern.firstMatch(in: lineText, range: NSRange(location: 0, length: (lineText as NSString).length)) {
                let indent = (lineText as NSString).substring(with: match.range(at: 1))
                let rest = (lineText as NSString).substring(with: match.range(at: 2))
                let newIndent: String
                let removedCount: Int
                if indent.hasPrefix("  ") {
                    newIndent = String(indent.dropFirst(2))
                    removedCount = 2
                } else if indent.hasPrefix("\t") {
                    newIndent = String(indent.dropFirst(1))
                    removedCount = 1
                } else {
                    newIndent = String(indent.dropFirst(1))
                    removedCount = 1
                }
                let newLine = "\(newIndent)\(rest)"
                if shouldChangeText(in: lineRange, replacementString: newLine) {
                    storage.replaceCharacters(in: lineRange, with: newLine)
                    didChangeText()
                    setSelectedRange(NSRange(location: max(lineRange.location, sel.location - removedCount), length: 0))
                    return true
                }
            }
        }

        return false
    }

    /// Symmetric with backspace-after-the-image: forward-deleting INTO a
    /// hidden token removes the whole image instead of eating a markup
    /// character the user cannot see.
    override func deleteForward(_ sender: Any?) {
        if selectedRange().length == 0, let storage = textStorage,
           let token = ImageStore.tokens(in: storage.string)
               .first(where: { $0.range.location == selectedRange().location }),
           storage.attribute(.notyHidden, at: token.range.location,
                             effectiveRange: nil) != nil {
            deleteImageToken(token)
            return
        }
        super.deleteForward(sender)
    }

    /// Deletes a hidden image token as one undoable edit. When the token
    /// occupies a whole line its line break goes along so the note does not
    /// keep an empty line where the picture was; an inline token keeps the
    /// surrounding line breaks untouched. Selecting the range and letting
    /// super delete keeps the removal grouped as a single ⌘Z step.
    func deleteImageToken(_ token: (id: String, width: CGFloat?, range: NSRange)) {
        guard let storage = textStorage else { return }
        let ns = storage.string as NSString
        var range = token.range
        let precededByBreak = range.location == 0 || ns.character(at: range.location - 1) == 10
        let followedByBreak = NSMaxRange(range) == ns.length || ns.character(at: NSMaxRange(range)) == 10
        if precededByBreak && followedByBreak {
            if NSMaxRange(range) < ns.length {
                range.length += 1
            } else if range.location > 0 {
                range = NSRange(location: range.location - 1, length: range.length + 1)
            }
        }
        setSelectedRange(range)
        super.deleteBackward(nil)
    }


    // MARK: Character-like image navigation

    /// A hidden image token collapses to zero glyphs but should still walk
    /// like one character: arrow keys never park the caret inside the dozens
    /// of invisible markup characters. Left/right snap to the edge in the
    /// direction of travel; up/down land on the nearer edge.
    override func moveRight(_ sender: Any?) {
        super.moveRight(sender)
        snapCaretOutOfHiddenImageToken(edge: .trailing)
    }

    override func moveLeft(_ sender: Any?) {
        super.moveLeft(sender)
        snapCaretOutOfHiddenImageToken(edge: .leading)
    }

    override func moveUp(_ sender: Any?) {
        super.moveUp(sender)
        snapCaretOutOfHiddenImageToken(edge: .nearest)
    }

    override func moveDown(_ sender: Any?) {
        super.moveDown(sender)
        snapCaretOutOfHiddenImageToken(edge: .nearest)
    }

    private enum ImageCaretEdge { case leading, trailing, nearest }

    private func snapCaretOutOfHiddenImageToken(edge: ImageCaretEdge) {
        guard let storage = textStorage else { return }
        let caret = selectedRange()
        guard caret.length == 0 else { return }
        for token in ImageStore.tokens(in: storage.string)
        where caret.location > token.range.location && caret.location < NSMaxRange(token.range) {
            guard storage.attribute(.notyHidden, at: token.range.location,
                                    effectiveRange: nil) != nil else { return }
            let target: Int
            switch edge {
            case .leading: target = token.range.location
            case .trailing: target = NSMaxRange(token.range)
            case .nearest:
                let mid = token.range.location + token.range.length / 2
                target = caret.location <= mid ? token.range.location : NSMaxRange(token.range)
            }
            setSelectedRange(NSRange(location: target, length: 0))
            return
        }
    }

    /// The hidden image token a caret-backspace would eat into, if any: the
    /// caret sits inside/right after the markup (arrow keys can walk it onto
    /// the collapsed line), or directly below the image where deleting would
    /// consume the token line's newline.
    private func hiddenImageTokenAtDeletionPoint() -> (id: String, width: CGFloat?, range: NSRange)? {
        guard let storage = textStorage else { return nil }
        let caret = selectedRange().location
        let ns = storage.string as NSString
        for token in ImageStore.tokens(in: storage.string) {
            guard token.range.location < storage.length,
                  storage.attribute(.notyHidden, at: token.range.location,
                                    effectiveRange: nil) != nil else { continue }
            if caret > token.range.location, caret <= NSMaxRange(token.range) { return token }
            if caret == NSMaxRange(token.range) + 1, caret > 0,
               ns.character(at: caret - 1) == 10 { return token }
        }
        return nil
    }

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        registerForDraggedTypes([.fileURL, .tiff, .png])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL, .tiff, .png])
    }

    override func viewDidMoveToWindow() {
        // A closed or recycled note panel must not keep undo groups that point
        // at this text storage: a later ⌘Z would invoke them on a dead object
        // (EXC_BAD_ACCESS in _NSUndoStack.popAndInvoke).
        if window == nil { undoManager?.removeAllActions() }
        super.viewDidMoveToWindow()
        TaskTextView.wireEditMenu()
    }

    /// The Edit menu is built in AppDelegate, but the insert action belongs to
    /// whichever note has focus, so the item's target is left nil and travels
    /// the responder chain to this view.
    private static var editMenuWired = false

    private static func wireEditMenu() {
        guard !editMenuWired, let mainMenu = NSApp.mainMenu else { return }
        guard let edit = mainMenu.items.first(where: {
            $0.submenu?.title == L10n.text("menu.edit")
        })?.submenu else { return }
        let action = #selector(insertImageFromPanel(_:))
        guard !edit.items.contains(where: { $0.action == action }) else {
            editMenuWired = true
            return
        }
        edit.addItem(.separator())
        edit.addItem(withTitle: L10n.text("menu.insert_image"),
                     action: action, keyEquivalent: "")
        editMenuWired = true
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if toggleBox(at: point) { return }
        // ⌘-click follows a link. A plain click has to keep placing the caret —
        // the note is a thing you edit first and read second.
        if event.modifierFlags.contains(.command), openLink(at: point) { return }
        super.mouseDown(with: event)
    }

    /// Returns true when the click landed on a link and opened it.
    private func openLink(at point: NSPoint) -> Bool {
        guard let storage = textStorage, storage.length > 0 else { return false }
        let index = min(characterIndexForInsertion(at: point), storage.length - 1)
        guard let value = storage.attribute(.link, at: index, effectiveRange: nil) else { return false }
        // The engine only ever stores a vetted URL here, but this is the point
        // where a note's own text would reach NSWorkspace, so it is checked again.
        let raw = (value as? URL)?.absoluteString ?? value as? String
        guard let raw, let url = EditorStyleEngine.openableURL(raw) else { return false }
        NSWorkspace.shared.open(url)
        return true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let lm = layoutManager, let tc = textContainer,
              let storage = textStorage else { return }
        let ns = storage.mutableString
        guard ns.length > 0, !visibleRect.isEmpty else { return }

        let origin = textContainerOrigin
        var containerVisible = visibleRect
        containerVisible.origin.x -= origin.x
        containerVisible.origin.y -= origin.y
        let visibleGlyphs = lm.glyphRange(forBoundingRect: containerVisible, in: tc)
        let visibleCharacters = lm.characterRange(forGlyphRange: visibleGlyphs,
                                                   actualGlyphRange: nil)
        let safeLocation = min(visibleCharacters.location, ns.length)
        let safeLength = min(visibleCharacters.length, ns.length - safeLocation)
        let visibleRange = NSRange(location: safeLocation, length: safeLength)

        ns.enumerateSubstrings(in: visibleRange, options: .byLines) { line, lineRange, _, _ in
            guard let line, Tasks.isTask(line) else { return }
            let lineText = line as NSString
            let indentRange = lineText.range(of: "^[ \\t]*", options: .regularExpression)
            let indentCount = indentRange.location != NSNotFound ? indentRange.length : 0
            let glyphs = lm.glyphRange(forCharacterRange: NSRange(location: lineRange.location + indentCount, length: 1),
                                       actualCharacterRange: nil)
            var box = lm.boundingRect(forGlyphRange: glyphs, in: tc)
            box.origin.x += origin.x
            box.origin.y += origin.y
            self.addCursorRect(box.insetBy(dx: -4, dy: -3), cursor: .pointingHand)
        }
    }

    /// Returns true when the click landed on a checkbox and was consumed.
    private func toggleBox(at point: NSPoint) -> Bool {
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage else { return false }
        let ns = string as NSString
        guard ns.length > 0 else { return false }

        let index = min(characterIndexForInsertion(at: point), max(0, ns.length - 1))
        let line = ns.lineRange(for: NSRange(location: index, length: 0))
        guard line.length > 0 else { return false }

        let lineText = ns.substring(with: line)
        let indentRange = (lineText as NSString).range(of: "^[ \\t]*", options: .regularExpression)
        let indentCount = indentRange.location != NSNotFound ? indentRange.length : 0
        guard line.length > indentCount else { return false }

        let first = ns.character(at: line.location + indentCount)
        guard first == Tasks.open.unicodeScalars.first!.value ||
              first == Tasks.done.unicodeScalars.first!.value else { return false }

        let glyphs = lm.glyphRange(forCharacterRange: NSRange(location: line.location + indentCount, length: 1),
                                   actualCharacterRange: nil)
        var box = lm.boundingRect(forGlyphRange: glyphs, in: tc)
        box.origin.x += textContainerOrigin.x
        box.origin.y += textContainerOrigin.y
        guard box.insetBy(dx: -4, dy: -3).contains(point) else { return false }

        let target = NSRange(location: line.location + indentCount, length: 1)
        let flipped = String(first == Tasks.open.unicodeScalars.first!.value ? Tasks.done : Tasks.open)
        guard shouldChangeText(in: target, replacementString: flipped) else { return true }
        storage.replaceCharacters(in: target, with: flipped)
        didChangeText()
        return true
    }

    // MARK: Images

    /// A plain-text view validates ⌘V off when the pasteboard holds only image
    /// data, which would keep paste(_:) from ever seeing it. Claim the command
    /// whenever the clipboard can provide an image.
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if [#selector(notyToggleBold(_:)), #selector(notyToggleItalic(_:)),
            #selector(notyToggleStrike(_:)), #selector(notyToggleHighlight(_:))].contains(item.action) {
            return isEditable && !hasMarkedText()
        }
        if (item.action == #selector(paste(_:)) || item.action == #selector(pasteAsPlainText(_:))),
           ImagePasteboard.canProvideImage(.general) {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    /// An image on the pasteboard becomes a token on its own line; everything
    /// else keeps the plain-text paste behaviour.
    override func paste(_ sender: Any?) {
        let ids = ImagePasteboard.imageIDs(from: .general)
        guard !ids.isEmpty else {
            super.paste(sender)
            return
        }
        insertImageTokens(ids.map { ImageStore.token(id: $0, width: nil) })
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        ImagePasteboard.canProvideImage(sender.draggingPasteboard)
            ? .copy : super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let ids = ImagePasteboard.imageIDs(from: sender.draggingPasteboard)
        guard !ids.isEmpty else { return super.performDragOperation(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        setSelectedRange(NSRange(location: characterIndexForInsertion(at: point), length: 0))
        insertImageTokens(ids.map { ImageStore.token(id: $0, width: nil) })
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        menu.addItem(.separator())
        let item = NSMenuItem(title: L10n.text("menu.insert_image"),
                              action: #selector(insertImageFromPanel(_:)),
                              keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return menu
    }

    @objc func insertImageFromPanel(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        let ids = panel.urls.compactMap { ImagePasteboard.saveFile(at: $0) }
        insertImageTokens(ids.map { ImageStore.token(id: $0, width: nil) })
    }

    /// Insert each token on its own line at the caret as one undoable edit —
    /// the same shouldChangeText / replaceCharacters / didChangeText pattern
    /// as EditorBridge.toggleTaskLine, so undo and the style pipeline see a
    /// normal text change. The caret lands on a fresh line BELOW the token, so
    /// the next keystroke continues the note instead of touching the markup.
    func insertImageTokens(_ tokens: [String]) {
        guard !tokens.isEmpty, let storage = textStorage else { return }
        let ns = storage.string as NSString
        var range = selectedRange()
        if range.location == NSNotFound { range = NSRange(location: ns.length, length: 0) }
        range = NSIntersectionRange(range, NSRange(location: 0, length: ns.length))
        let atLineStart = range.location == 0 || ns.character(at: range.location - 1) == 10
        let atLineEnd = NSMaxRange(range) >= ns.length
            || ns.character(at: NSMaxRange(range)) == 10
        var insertion = tokens.joined(separator: "\n") + "\n"
        if !atLineStart { insertion = "\n" + insertion }
        if !atLineEnd { insertion += "\n" }
        guard shouldChangeText(in: range, replacementString: insertion) else { return }
        storage.replaceCharacters(in: range, with: insertion)
        didChangeText()
        setSelectedRange(NSRange(location: range.location + (insertion as NSString).length,
                                 length: 0))
    }
}

struct NoteTextView: NSViewRepresentable {
    @Binding var text: String
    let ink: NSColor
    let bridge: EditorBridge
    var autofocus: Bool
    var fontSize: CGFloat = 13.5
    var markdownEnabled: Bool = Settings.markdownStyling
    var textDirection: NoteTextDirection = .automatic
    /// Everything that affects how the text is drawn, as one cheap value. The
    /// alternative — comparing a freshly built NSColor and NSFont — is not
    /// reliably equal, so a full restyle ran on every re-render.
    var styleToken: String = ""
    var editable: Bool = true

    static func bodyFont(_ size: CGFloat) -> NSFont { Ink.body(size) }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder

        // An explicit TextKit 1 stack: a plain NSTextView would get TextKit 2,
        // where NSLayoutManager — and so the glyph hiding — is never consulted.
        let storage = NSTextStorage()
        let layout = HidingLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)

        let tv = TaskTextView(frame: .zero, textContainer: container)
        tv.autoresizingMask = [.width]
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.textContainer?.widthTracksTextView = true
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                            height: CGFloat.greatestFiniteMagnitude)
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.isEditable = editable
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.font = Self.bodyFont(fontSize)
        tv.textColor = ink
        tv.insertionPointColor = ink
        tv.textContainerInset = NSSize(width: 15, height: 6)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isContinuousSpellCheckingEnabled = true
        // AppKit paints .link ranges system blue by default, which fights every
        // paper colour in the deck. Keep the underline and the cursor, and let
        // the note's own ink through.
        tv.linkTextAttributes = [.underlineStyle: NSUnderlineStyle.single.rawValue,
                                 .cursor: NSCursor.pointingHand]
        tv.string = text
        scroll.documentView = tv
        bridge.textView = tv
        let activeLine = EditorStyleEngine.lineRange(
            containing: tv.selectedRange().location, in: storage.mutableString)
        Self.applyStyles(to: tv,
                         ranges: [NSRange(location: 0, length: storage.length)],
                         revealing: activeLine,
                         ink: ink,
                         size: fontSize,
                         markdownEnabled: markdownEnabled,
                         textDirection: textDirection)
        Self.applyTextDirection(textDirection, to: tv)
        context.coordinator.attach(to: tv)
        let overlays = NoteImageOverlayManager()
        overlays.attach(to: tv, scrollView: scroll)
        tv.imageOverlays = overlays
        overlays.refresh()
        if autofocus {
            DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView else { return }
        tv.isEditable = editable
        context.coordinator.parent = self
        context.coordinator.synchronize(tv)
        Self.applyTextDirection(textDirection, to: tv)
        if bridge.textView !== tv { bridge.textView = tv }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let tv = scroll.documentView as? NSTextView else { return }
        tv.delegate = nil
        tv.textStorage?.delegate = nil
        // See TaskTextView.viewDidMoveToWindow: pending undo groups must not
        // outlive the text view they would be invoked against.
        tv.undoManager?.removeAllActions()
    }

    static func applyTextDirection(_ direction: NoteTextDirection, to textView: NSTextView) {
        // Automatic is applied per paragraph by EditorStyleEngine. Assigning
        // NSTextView.alignment/baseWritingDirection here would rewrite every
        // paragraph back to AppKit's locale-based `.natural` alignment after
        // the engine had resolved its first strong character.
        guard direction != .automatic else { return }
        textView.baseWritingDirection = direction.writingDirection
        textView.alignment = direction.alignment
    }

    @discardableResult
    private static func applyStyles(to tv: NSTextView,
                                    ranges: [NSRange],
                                    revealing activeLine: NSRange?,
                                    ink: NSColor,
                                    size: CGFloat,
                                    markdownEnabled: Bool,
                                    textDirection: NoteTextDirection) -> [NSRange] {
        EditorStyleEngine.apply(to: tv,
                                ranges: ranges,
                                revealing: activeLine,
                                ink: ink,
                                size: size,
                                markdownEnabled: markdownEnabled,
                                textDirection: textDirection,
                                bodyFont: bodyFont,
                                isCompletedTask: { Tasks.marker(of: $0) == Tasks.done })
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        var parent: NoteTextView

        private var edits = EditorEditAccumulator()
        private var lastLine = NSRange(location: NSNotFound, length: 0)
        private var isApplyingStyles = false
        private var needsFullPass = false
        /// The style token last applied. Comparing one string beats rebuilding
        /// an NSColor and an NSFont and hoping they compare equal — they do not
        /// reliably, and every re-render then ran a full restyle.
        private var appliedStyle: String?

        init(_ p: NoteTextView) { parent = p }

        func attach(to tv: NSTextView) {
            tv.textStorage?.delegate = self
            lastLine = activeLine(in: tv)
            rememberConfiguration()
        }

        func synchronize(_ tv: NSTextView) {
            if tv.string != parent.text {
                // SwiftUI can update around every IME composition event. Never
                // replace the native string while the input method owns it.
                guard !tv.hasMarkedText() else {
                    needsFullPass = true
                    return
                }
                let selection = tv.selectedRange()
                isApplyingStyles = true
                tv.string = parent.text
                edits.clear()
                tv.setSelectedRange(clamped(selection, to: tv.string.utf16.count))
                isApplyingStyles = false
                needsFullPass = true
            }

            if configurationChanged() { needsFullPass = true }
            if needsFullPass { applyFullPassIfSafe(to: tv) }
        }

        func textStorage(_ textStorage: NSTextStorage,
                         didProcessEditing editedMask: NSTextStorageEditActions,
                         range editedRange: NSRange,
                         changeInLength delta: Int) {
            guard !isApplyingStyles, editedMask.contains(.editedCharacters) else { return }
            edits.record(editedRange)
        }

        /// Moving the caret to another line changes which markers are revealed.
        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isApplyingStyles,
                  let tv = notification.object as? NSTextView,
                  !tv.hasMarkedText() else { return }

            // TextKit can post a selection change while a character edit is
            // still being finalized. Touching attributes in that intermediate
            // state can leave the newly generated glyphs absent until a later
            // edit. Let textDidChange perform the one incremental style pass
            // after the edit notification has completed.
            guard !edits.hasPendingEdits else { return }

            let line = activeLine(in: tv)

            guard parent.markdownEnabled else {
                lastLine = line
                return
            }
            guard line.location != lastLine.location else { return }

            let previous = lastLine
            lastLine = line
            applyIncremental([previous, line], to: tv, invalidateCursors: false)
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplyingStyles,
                  let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string

            // Binding updates are safe during composition; attributes, layout,
            // cursor rectangles, and selection writes are deliberately deferred.
            guard !tv.hasMarkedText() else { return }

            if needsFullPass {
                applyFullPassIfSafe(to: tv)
                return
            }
            let dirty = consumeEdits(in: tv)
            if !dirty.isEmpty {
                applyIncremental(dirty, to: tv, invalidateCursors: true)
            } else {
                lastLine = activeLine(in: tv)
            }
        }

        private func consumeEdits(in tv: NSTextView) -> [NSRange] {
            guard let storage = tv.textStorage else { return [] }
            return edits.consume(in: storage.mutableString, hasMarkedText: tv.hasMarkedText())
        }

        private func applyIncremental(_ ranges: [NSRange], to tv: NSTextView,
                                      invalidateCursors: Bool) {
            guard !tv.hasMarkedText(), !ranges.isEmpty else { return }

            let line = activeLine(in: tv)
            isApplyingStyles = true
            NoteTextView.applyStyles(to: tv,
                                     ranges: ranges,
                                     revealing: line,
                                     ink: parent.ink,
                                     size: parent.fontSize,
                                     markdownEnabled: parent.markdownEnabled,
                                     textDirection: parent.textDirection)
            isApplyingStyles = false
            lastLine = line
            // The hidden-token set may have changed; overlays and reserved line
            // heights are rebuilt from the freshly styled attributes.
            (tv as? TaskTextView)?.imageOverlays?.refresh()
            if invalidateCursors { tv.window?.invalidateCursorRects(for: tv) }
        }

        private func applyFullPassIfSafe(to tv: NSTextView) {
            guard !tv.hasMarkedText(), let storage = tv.textStorage else {
                needsFullPass = true
                return
            }

            let viewport = EditorViewport(tv)
            defer { viewport?.restore(in: tv) }

            let font = NoteTextView.bodyFont(parent.fontSize)
            let line = activeLine(in: tv)
            isApplyingStyles = true
            tv.textColor = parent.ink
            tv.insertionPointColor = parent.ink
            tv.font = font
            NoteTextView.applyStyles(to: tv,
                                     ranges: [NSRange(location: 0, length: storage.length)],
                                     revealing: line,
                                     ink: parent.ink,
                                     size: parent.fontSize,
                                     markdownEnabled: parent.markdownEnabled,
                                     textDirection: parent.textDirection)
            isApplyingStyles = false

            edits.clear()
            lastLine = line
            needsFullPass = false
            rememberConfiguration()
            (tv as? TaskTextView)?.imageOverlays?.refresh()
            tv.window?.invalidateCursorRects(for: tv)
        }

        private func activeLine(in tv: NSTextView) -> NSRange {
            guard let storage = tv.textStorage else {
                return NSRange(location: 0, length: 0)
            }
            return EditorStyleEngine.lineRange(containing: tv.selectedRange().location,
                                               in: storage.mutableString)
        }

        private func configurationChanged() -> Bool {
            appliedStyle != configurationToken
        }

        private func rememberConfiguration() {
            appliedStyle = configurationToken
        }

        private var configurationToken: String {
            "\(parent.styleToken)|\(parent.textDirection.rawValue)"
        }

        private func clamped(_ selection: NSRange, to length: Int) -> NSRange {
            let location = min(selection.location == NSNotFound ? length : selection.location, length)
            return NSRange(location: location,
                           length: min(selection.length, length - location))
        }

        /// Code is not prose: no red underlines under the identifiers in a
        /// fenced block.
        func textView(_ textView: NSTextView, shouldSetSpellingState value: Int,
                      range affectedCharRange: NSRange) -> Int {
            guard value != 0, let storage = textView.textStorage,
                  affectedCharRange.location < storage.length else { return value }
            let inCode = storage.attribute(.notyCodeBlock, at: affectedCharRange.location,
                                           effectiveRange: nil) != nil
            return inCode ? 0 : value
        }

        /// Return on a task line starts the next task; on an empty one, ends the list.
        func textView(_ tv: NSTextView, shouldChangeTextIn range: NSRange,
                      replacementString replacement: String?) -> Bool {
            // Custom checkbox/image actions also pass here; isEditable alone
            // only stops AppKit's standard keyboard editing commands.
            guard parent.editable && tv.isEditable else { return false }
            guard replacement == "\n" else { return true }
            let ns = tv.string as NSString
            guard range.location <= ns.length else { return true }
            let line = ns.lineRange(for: NSRange(location: range.location, length: 0))
            let text = ns.substring(with: line)
            guard Tasks.isTask(text) else { return true }

            if Tasks.stripped(text.trimmingCharacters(in: .newlines)).isEmpty {
                let clear = NSRange(location: line.location,
                                    length: min(line.length, ns.length - line.location))
                if tv.shouldChangeText(in: clear, replacementString: "") {
                    tv.textStorage?.replaceCharacters(in: clear, with: "")
                    tv.didChangeText()
                }
                return false
            }
            tv.insertText("\n" + Tasks.openPrefix, replacementRange: range)
            return false
        }
    }
}

// MARK: - Editor

struct NoteTextDirectionLabel: View {
    let direction: NoteTextDirection
    let foreground: Color

    var body: some View {
        Group {
            if let symbol = direction.symbol {
                Image(systemName: symbol)
                    .font(Ink.bodyFont(11).weight(.semibold))
            } else {
                Text(L10n.text("direction.auto_short"))
                    .font(Ink.bodyFont(9.5).weight(.semibold))
            }
        }
        .foregroundStyle(foreground)
        .frame(width: direction == .automatic ? 27 : 18, height: 18)
        .contentShape(Rectangle())
    }
}

struct NoteTextDirectionMenu: View {
    let direction: NoteTextDirection
    let foreground: Color
    let select: (NoteTextDirection) -> Void

    var body: some View {
        Menu {
            ForEach(NoteTextDirection.allCases) { option in
                Button(option == direction ? "✓ \(option.title)" : option.title) {
                    select(option)
                }
            }
        } label: {
            NoteTextDirectionLabel(direction: direction, foreground: foreground)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        // Borderless menus use the control tint for their label on macOS,
        // overriding the label's foreground style (most visibly for "Auto").
        .tint(foreground)
        .fixedSize()
        .help(L10n.format("help.text_direction", direction.title))
    }
}

struct NoteEditorView: View {
    let note: Note
    @ObservedObject var deck: DeckModel
    unowned let controller: DeckController
    var onRight: Bool = true

    @ObservedObject private var store = NoteStore.shared
    private var text: String { store.note(id: note.id)?.body ?? "" }
    private var title: String { store.note(id: note.id)?.title ?? "" }
    private var textBinding: Binding<String> {
        Binding(get: { text }, set: { store.updateBody(id: note.id, body: $0) })
    }
    private var titleBinding: Binding<String> {
        Binding(get: { title }, set: { store.updateTitle(id: note.id, title: $0) })
    }
    @State private var detaching = false
    @FocusState private var findFocused: Bool
    @FocusState private var titleFocused: Bool

    private var pal: NoteColor { note.palette }

    var body: some View {
        HStack(spacing: 0) {
            if onRight { gutter; sheet } else { sheet; gutter }
        }
        .opacity(deck.detachingID == note.id ? 0 : 1)
        .frame(width: deck.noteSize.width, height: deck.noteSize.height)
        .background(
            noteShape
                .fill(LinearGradient(colors: [pal.paper, pal.paper.opacity(0.88)],
                                     startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.34), radius: 28, x: onRight ? -12 : 12, y: 12)
        )
        .clipShape(noteShape)
        .overlay(noteShape.strokeBorder(Color.black.opacity(0.07), lineWidth: 0.5))
        .onChange(of: deck.findQuery) { _, q in
            if q != nil { findFocused = true } else { deck.bridge.focusText() }
        }
        .onDisappear { flush() }
    }

    /// Rounded where it leaves the deck, square where it meets the screen edge.
    private var noteShape: UnevenRoundedRectangle { edgeTabShape(onRight: onRight, radius: 14) }

    // MARK: The note itself

    private var sheet: some View {
        VStack(spacing: 0) {
            header
            if deck.findQuery != nil { findBar }
            NoteTextView(text: textBinding, ink: NSColor(pal.ink),
                         bridge: deck.bridge, autofocus: true,
                         fontSize: deck.fontSize,
                         markdownEnabled: deck.markdown,
                         textDirection: note.textDirection,
                         styleToken: "\(note.color)|\(deck.fontSize)|\(deck.fontName)|\(deck.markdown)")
            footer
        }
    }

    /// The note's own tab, carried along so it reads as growing out of the deck.
    /// With the title-column preference on, the same strip lists every note.
    private var gutter: some View {
        gutterBody
            .overlay(alignment: onRight ? .trailing : .leading) {
                if deck.edgeLine {
                    EdgeLine()
                        .stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        .foregroundStyle(pal.ink.opacity(0.22))
                        .frame(width: 1)
                }
            }
    }

    @ViewBuilder
    private var gutterBody: some View {
        if deck.edgeTitles {
            titleColumn
        } else {
            singleTitle
        }
    }

    /// `rotationEffect` is a render transform, not a layout one: a rotated label
    /// still *measures* at its unrotated width, so the tint has to be sized on its
    /// own and the label clipped into it, or the background bleeds across the note.
    private var singleTitle: some View {
        Rectangle()
            .fill(pal.dash.opacity(0.20))
            .frame(width: DeckGeom.gutterWidth)
            .overlay {
                Text(note.displayTitle.uppercased())
                    .font(Ink.tabFont)
                    .tracking(Ink.tabTracking)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(pal.ink.opacity(0.7))
                    .frame(width: DeckGeom.editorHeight - 44)
                    .rotationEffect(.degrees(onRight ? 90 : -90))
            }
            .clipped()
            .gesture(detachGesture(requireHorizontal: false))
    }

    private var titleColumn: some View {
        let active = store.active
        let layout = EdgeTitleColumn.layout(
            notes: active.map { EdgeTitleNote(id: $0.id, title: $0.displayTitle) },
            currentID: note.id,
            height: deck.noteSize.height,
            enabled: true)
        return fittedColumn(active: active, layout: layout)
            .frame(width: DeckGeom.gutterWidth, height: deck.noteSize.height)
            .clipped()
    }

    @ViewBuilder
    private func fittedColumn(active: [Note], layout: EdgeTitleLayout) -> some View {
        if layout.scrolls {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    titleStack(active: active, layout: layout)
                }
                .onAppear { proxy.scrollTo(note.id, anchor: .center) }
                .onChange(of: note.id) { _, id in
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        } else {
            titleStack(active: active, layout: layout)
        }
    }

    private func titleStack(active: [Note], layout: EdgeTitleLayout) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(active.enumerated()), id: \.element.id) { index, item in
                if layout.slots.indices.contains(index) {
                    titleSlot(item,
                              height: layout.slots[index].height,
                              highlighted: layout.slots[index].highlighted,
                              showsDivider: index < active.count - 1)
                }
            }
        }
    }

    /// Other notes sit on their own paper, dimmed. The open note keeps full
    /// paper and a colour bar on the inner edge. Pulling that strip outward
    /// still detaches the note; the gesture stays simultaneous so the column
    /// can scroll.
    @ViewBuilder
    private func titleSlot(_ item: Note, height: CGFloat, highlighted: Bool,
                           showsDivider: Bool) -> some View {
        let slot = titleSlotChrome(item, height: height, highlighted: highlighted,
                                   showsDivider: showsDivider)
        if highlighted {
            slot.simultaneousGesture(detachGesture(requireHorizontal: true))
        } else {
            slot
        }
    }

    private func titleSlotChrome(_ item: Note, height: CGFloat, highlighted: Bool,
                                 showsDivider: Bool) -> some View {
        let ink = item.palette.ink
        return ZStack {
            item.palette.paper
            if !highlighted {
                Color.black.opacity(0.22)
            }
            VerticalTabLabel(title: item.displayTitle,
                             strip: max(height, 1),
                             onRight: onRight,
                             ink: highlighted ? ink : ink.opacity(0.55))
        }
        .frame(width: DeckGeom.gutterWidth, height: height)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle().fill(Color.black.opacity(0.12)).frame(height: 0.5)
            }
        }
        .overlay(alignment: onRight ? .leading : .trailing) {
            if highlighted {
                Rectangle().fill(item.palette.dash).frame(width: 3)
            }
        }
        .contentShape(Rectangle())
        .help(item.displayTitle)
        .id(item.id)
        .onTapGesture {
            guard item.id != note.id else { return }
            flush()
            controller.expand(item.id)
        }
    }

    /// Grab the tab and pull the note off the deck: past the threshold the
    /// floating panel takes over under the cursor, and the sheet here hides
    /// but stays in the hierarchy — removing it would end this very gesture
    /// mid-drag. Horizontal-only lets a scrolling title column keep its scroll.
    private func detachGesture(requireHorizontal: Bool) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { v in
                let pull = onRight ? -v.translation.width : v.translation.width
                let outward = pull > 40 && (!requireHorizontal
                    || abs(v.translation.width) > abs(v.translation.height))
                if detaching {
                    FloatingNotes.shared.dragTo(NSEvent.mouseLocation)
                } else if outward {
                    detaching = true
                    deck.isDragging = true
                    flush()
                    controller.detachExpandedNote(at: NSEvent.mouseLocation)
                }
            }
            .onEnded { _ in
                guard detaching else { return }
                detaching = false
                deck.isDragging = false
                controller.finishDetach()
            }
    }

    private var header: some View {
        HStack(spacing: 8) {
            // No `prompt:` — a plain-style field draws its placeholder in the
            // system secondary label colour and ignores every modifier put on
            // it, which reads as white on the paper in dark mode. A derived
            // title always shows *as* the placeholder, so it has to be our own
            // Text, which styles like anything else.
            ZStack(alignment: .leading) {
                if title.isEmpty {
                    Text(note.hasCustomTitle ? L10n.text("note.title_prompt") : (Note.derivedTitle(from: text).isEmpty ? L10n.text("note.untitled") : Note.derivedTitle(from: text)))
                        .foregroundStyle(pal.ink.opacity(titleFocused ? 0.35 : 0.92))
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
                TextField("", text: titleBinding)
                    .textFieldStyle(.plain)
                    .foregroundStyle(pal.ink.opacity(0.92))
                    .focused($titleFocused)
            }
            .font(Ink.bodyFont(12.5).weight(.semibold))
            .tint(pal.ink)
            .onSubmit {
                flushTitle()
                deck.bridge.focusText()
            }
            .contextMenu {
                if note.hasCustomTitle {
                    Button(L10n.text("note.title_reset")) {
                        NoteStore.shared.updateTitle(id: note.id, title: "")
                    }
                }
            }

            Spacer(minLength: 6)
            NoteWindowButtons(noteID: note.id) {
                flush()
                controller.collapseToRest()
            }
            Text(store.unsavedIDs.contains(note.id)
                 ? L10n.text("note.not_saved")
                 : L10n.format("note.saved", Fmt.ago(note.modified)))
                .font(Ink.bodyFont(10))
                .foregroundStyle(pal.ink.opacity(0.42))
            Button { NoteStore.shared.togglePin(id: note.id) } label: {
                Image(systemName: note.pinned ? "pin.fill" : "pin")
                    .font(Ink.bodyFont(11).weight(.semibold))
                    .rotationEffect(.degrees(note.pinned ? 0 : 32))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(pal.ink.opacity(note.pinned ? 0.85 : 0.4))
            .help(note.pinned ? L10n.text("help.unpin") : L10n.text("help.pin"))

            NoteTextDirectionMenu(direction: note.textDirection,
                                  foreground: pal.ink.opacity(0.5)) {
                NoteStore.shared.setTextDirection(id: note.id, direction: $0)
            }

            Button { deck.bridge.toggleTaskLine() } label: {
                Image(systemName: "checklist")
                    .font(Ink.bodyFont(11).weight(.semibold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(pal.ink.opacity(0.5))
            .help(L10n.text("help.task"))
            Button { deck.findQuery = deck.findQuery == nil ? "" : nil } label: {
                Image(systemName: "magnifyingglass")
                    .font(Ink.bodyFont(10.5).weight(.semibold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(pal.ink.opacity(0.5))
            .help(L10n.text("help.find"))
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
    }

    private var findBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(Ink.bodyFont(10)).foregroundStyle(pal.ink.opacity(0.45))
            TextField(L10n.text("note.find_placeholder"), text: Binding(
                get: { deck.findQuery ?? "" },
                set: { deck.findQuery = $0; deck.bridge.recount($0) }))
                .textFieldStyle(.plain)
                .font(Ink.bodyFont(12))
                .foregroundStyle(pal.ink)
                .focused($findFocused)
                .onSubmit { deck.bridge.findNext(deck.findQuery ?? "") }
            Text(deck.bridge.matchCount == 0 ? "—" : "\(deck.bridge.matchCount)")
                .font(Ink.bodyFont(10.5).monospacedDigit())
                .foregroundStyle(pal.ink.opacity(0.45))
            Button { deck.bridge.findNext(deck.findQuery ?? "", forward: false) } label: {
                Image(systemName: "chevron.up").font(Ink.bodyFont(9).weight(.bold))
            }.buttonStyle(.plain).foregroundStyle(pal.ink.opacity(0.55))
            Button { deck.bridge.findNext(deck.findQuery ?? "") } label: {
                Image(systemName: "chevron.down").font(Ink.bodyFont(9).weight(.bold))
            }.buttonStyle(.plain).foregroundStyle(pal.ink.opacity(0.55))
        }
        .padding(.horizontal, 14)
        .frame(height: 28)
        .background(pal.dash.opacity(0.12))
    }

    private var footer: some View {
        HStack(spacing: 7) {
            ForEach(Array(NoteColor.all.enumerated()), id: \.offset) { idx, c in
                Button { NoteStore.shared.setColor(id: note.id, color: idx) } label: {
                    Circle()
                        .fill(c.dash)
                        .frame(width: 12, height: 12)
                        .overlay(
                            Circle().strokeBorder(pal.ink.opacity(0.55),
                                                  lineWidth: idx == note.color ? 1.5 : 0)
                                .padding(-2)
                        )
                        .frame(width: 16, height: 16)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(c.localizedName)
            }
            Spacer(minLength: 8)
            footerButton(L10n.text("action.archive")) {
                NoteStore.shared.setArchived(id: note.id, true)
                controller.collapse()
            }
            footerButton(L10n.text("action.delete")) {
                NoteStore.shared.delete(id: note.id)
                controller.collapse()
            }
            footerButton(L10n.text("action.close")) { controller.collapse() }
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
    }

    private func footerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Ink.bodyFont(10.5).weight(.medium))
                .foregroundStyle(pal.ink.opacity(0.72))
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(pal.ink.opacity(0.08))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func flushTitle() { store.flush(id: note.id) }
    private func flush() { store.flush(id: note.id) }
}


/// After a numbered item is inserted mid-list, pushes the items below it (and
/// their sub-items, like 5.1) down by one so the numbering stays continuous.
enum OrderedListRenumber {
    struct Removal { var parent: [Int]; var threshold: Int; var wholeLines: Bool }

    /// The numbered item a deletion of `range` takes out of the list, if any: a
    /// whole line, or enough of its "2." prefix that it stops being an item.
    static func removal(deleting range: NSRange, in ns: NSString) -> Removal? {
        guard range.length > 0, range.location < ns.length else { return nil }
        let first = ns.lineRange(for: NSRange(location: range.location, length: 0))
        let line = ns.substring(with: first).trimmingCharacters(in: .newlines)
        guard let m = pattern.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else { return nil }
        let l = line as NSString
        let path = l.substring(with: m.range(at: 2)).split(separator: ".").compactMap { Int($0) }
        guard let value = path.last else { return nil }
        let prefixEnd = first.location + m.range(at: 5).location
        guard range.location < prefixEnd else { return nil }
        let after = ns.replacingCharacters(in: range, with: "") as NSString
        let lineAfter = after.lineRange(for: NSRange(location: min(range.location, max(0, after.length - 1)), length: 0))
        let textAfter = after.length == 0 ? "" : after.substring(with: lineAfter).trimmingCharacters(in: .newlines)
        let wholeLines = range.location == first.location && NSMaxRange(range) >= NSMaxRange(first)
        if !wholeLines {
            let stillItem = range.location == first.location ? false
                : pattern.firstMatch(in: textAfter, range: NSRange(location: 0, length: (textAfter as NSString).length)) != nil
            if stillItem { return nil }
        }
        var count = 1
        var loc = NSMaxRange(first)
        while loc < NSMaxRange(range), loc < ns.length {
            let full = ns.lineRange(for: NSRange(location: loc, length: 0))
            let t = ns.substring(with: full).trimmingCharacters(in: .newlines)
            if let mm = pattern.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)),
               NSMaxRange(full) <= NSMaxRange(range) {
                let p = (t as NSString).substring(with: mm.range(at: 2)).split(separator: ".").compactMap { Int($0) }
                if p.count == path.count, Array(p.dropLast()) == Array(path.dropLast()) { count += 1 }
            }
            loc = NSMaxRange(full)
        }
        return Removal(parent: Array(path.dropLast()), threshold: value + count, wholeLines: wholeLines)
    }

    private static let pattern = try! NSRegularExpression(
        pattern: "^([ \\t]*)((?:\\d+\\.)*\\d+)([.)])([ \\t]+)(.*)$")

    /// Tab and Shift+Tab move one item to another level. Its sub-items are
    /// renamed after it, the items it leaves behind close the gap, and the ones
    /// it joins make room.
    static func relevel(in ns: NSString, line: NSRange, newLine: String,
                        from old: [Int], to new: [Int]) -> (range: NSRange, text: String) {
        guard let oldLast = old.last, let newLast = new.last else { return (line, newLine) }
        let deeper = new.count > old.count
        let level = old.count - 1
        let tailStart = NSMaxRange(ns.lineRange(for: line))
        var loc = tailStart
        var out = ""
        var changed = false
        var lastChild = 0
        while loc < ns.length {
            let full = ns.lineRange(for: NSRange(location: loc, length: 0))
            var contentEnd = NSMaxRange(full)
            while contentEnd > full.location, ["\n", "\r"].contains(ns.substring(with: NSRange(location: contentEnd - 1, length: 1))) {
                contentEnd -= 1
            }
            let item = ns.substring(with: NSRange(location: full.location, length: contentEnd - full.location))
            let l = item as NSString
            guard let m = pattern.firstMatch(in: item, range: NSRange(location: 0, length: l.length)) else { break }
            let path = l.substring(with: m.range(at: 2)).split(separator: ".").compactMap { Int($0) }
            var next = path
            if path.count > old.count, path.starts(with: old) {
                lastChild = max(lastChild, path[old.count])
                next = deeper
                    ? Array(new.dropLast()) + [newLast + path[old.count]] + Array(path.dropFirst(old.count + 1))
                    : new + Array(path.dropFirst(old.count))
            } else if path.count > level, path.starts(with: old.dropLast()), path[level] > oldLast {
                if deeper {
                    next[level] -= 1
                } else {
                    next = new + [lastChild + path[level] - oldLast] + Array(path.dropFirst(old.count))
                }
            } else if !deeper, path.count >= new.count, path.starts(with: new.dropLast()) {
                if path[new.count - 1] >= newLast { next[new.count - 1] += 1 }
            } else if !path.starts(with: old.dropLast()) {
                break
            }
            var indent = l.substring(with: m.range(at: 1))
            let shallower = path.count - next.count
            if shallower > 0 {
                for _ in 0..<shallower {
                    if indent.hasPrefix("\t") { indent.removeFirst() } else { indent = String(indent.dropFirst(2)) }
                }
            } else {
                indent += String(repeating: "  ", count: -shallower)
            }
            changed = changed || next != path
            out += indent + next.map(String.init).joined(separator: ".")
                + l.substring(from: NSMaxRange(m.range(at: 2)))
                + ns.substring(with: NSRange(location: contentEnd, length: NSMaxRange(full) - contentEnd))
            loc = NSMaxRange(full)
        }
        guard changed else { return (line, newLine) }
        let eol = ns.substring(with: NSRange(location: NSMaxRange(line), length: tailStart - NSMaxRange(line)))
        return (NSRange(location: line.location, length: loc - line.location), newLine + eol + out)
    }

    static func shiftFollowing(in ns: NSString, from start: Int, inserted: [Int]) -> (end: Int, text: String)? {
        guard let value = inserted.last else { return nil }
        return shift(in: ns, from: start, parent: Array(inserted.dropLast()), threshold: value - 1, delta: 1)
    }

    /// Items at `parent`'s level numbered `threshold` or more move by `delta`;
    /// their sub-items follow along. Lower-numbered lines (the orphaned
    /// sub-items of a removed item) are passed over untouched.
    static func shift(in ns: NSString, from start: Int, parent: [Int], threshold: Int, delta: Int) -> (end: Int, text: String)? {
        let depth = parent.count + 1
        var loc = start
        var out = ""
        var changed = false
        while loc < ns.length {
            let full = ns.lineRange(for: NSRange(location: loc, length: 0))
            var contentEnd = full.location + full.length
            while contentEnd > full.location, ["\n", "\r"].contains(ns.substring(with: NSRange(location: contentEnd - 1, length: 1))) {
                contentEnd -= 1
            }
            let line = ns.substring(with: NSRange(location: full.location, length: contentEnd - full.location))
            guard let m = pattern.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else { break }
            let l = line as NSString
            var path = l.substring(with: m.range(at: 2)).split(separator: ".").compactMap { Int($0) }
            guard path.count >= depth, Array(path.prefix(depth - 1)) == parent else { break }
            let eol = ns.substring(with: NSRange(location: contentEnd, length: full.location + full.length - contentEnd))
            if path[depth - 1] < threshold {
                out += line + eol
            } else {
                path[depth - 1] += delta
                changed = true
                out += l.substring(with: m.range(at: 1))
                    + path.map(String.init).joined(separator: ".")
                    + l.substring(with: m.range(at: 3)) + l.substring(with: m.range(at: 4))
                    + l.substring(with: m.range(at: 5)) + eol
            }
            loc = NSMaxRange(full)
        }
        return changed ? (loc, out) : nil
    }
}
