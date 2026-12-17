import AppKit
import SwiftUI

/// Bold, italic and strikethrough as Markdown — `**`, `*` and `~~` in the note
/// itself, which the editor's Markdown styling already draws.
///
/// The text *is* the format. Nothing is hidden for the caret to step around,
/// typing, input methods, find and undo behave as they do for any other text,
/// and the note reads the same in an older Noty, in the synced `.md` file and
/// on a phone. (An earlier draft stored hidden HTML spans; every one of those
/// places showed the tags.)
enum NoteFormatting {
    enum Command: CaseIterable {
        case bold, italic, strike, highlight

        var marker: String {
            switch self {
            case .bold: "**"
            case .italic: "*"
            case .strike: "~~"
            case .highlight: "=="
            }
        }
    }

    /// One replacement spanning everything the command touched — so a single
    /// undo reverses it — and the selection to show afterwards.
    struct Edit: Equatable {
        var range: NSRange
        var replacement: String
        var selection: NSRange
    }

    /// Wrap the selection in the command's marker, or unwrap it when it is
    /// already wrapped.
    ///
    /// A selection across lines formats each line's content on its own:
    /// Markdown emphasis does not cross a line break. List, task, heading and
    /// quote markers stay outside, so the line is still a list item, and
    /// image lines are left alone. With nothing selected, an empty pair goes
    /// in with the caret between — or comes out again, if the caret sits in one.
    static func toggle(_ command: Command, in text: String, selection: NSRange) -> Edit? {
        let ns = text as NSString
        guard selection.location != NSNotFound, NSMaxRange(selection) <= ns.length else { return nil }
        let marker = command.marker
        let m = (marker as NSString).length

        if selection.length == 0 {
            let at = selection.location
            if wrapsOutside(NSRange(location: at, length: 0), in: ns, command) {
                return Edit(range: NSRange(location: at - m, length: 2 * m), replacement: "",
                            selection: NSRange(location: at - m, length: 0))
            }
            return Edit(range: NSRange(location: at, length: 0), replacement: marker + marker,
                        selection: NSRange(location: at + m, length: 0))
        }

        let segments = contentSegments(of: selection, in: ns)
        guard !segments.isEmpty else { return nil }
        let wrapped = segments.map { wrapping(of: $0, in: ns, command) }
        let unwrapping = wrapped.allSatisfy { $0 != nil }

        // Each segment's own replacement: the range it rewrites, the new text,
        // and where its content sits inside that text.
        struct Piece { var range: NSRange; var text: String; var content: NSRange }
        let pieces: [Piece] = zip(segments, wrapped).map { segment, found in
            guard let found else {
                return Piece(range: segment, text: marker + ns.substring(with: segment) + marker,
                             content: NSRange(location: m, length: segment.length))
            }
            let content = found.content
            guard unwrapping else {
                return Piece(range: segment, text: ns.substring(with: segment),
                             content: NSRange(location: content.location - segment.location, length: content.length))
            }
            return Piece(range: found.whole, text: ns.substring(with: content),
                         content: NSRange(location: 0, length: content.length))
        }

        let start = pieces[0].range.location
        let end = NSMaxRange(pieces[pieces.count - 1].range)
        var replacement = ""
        var cursor = start
        var written = 0
        var firstContent = 0, lastContentEnd = 0
        for (i, piece) in pieces.enumerated() {
            let gap = ns.substring(with: NSRange(location: cursor, length: piece.range.location - cursor))
            replacement += gap
            written += (gap as NSString).length
            if i == 0 { firstContent = written + piece.content.location }
            lastContentEnd = written + NSMaxRange(piece.content)
            replacement += piece.text
            written += (piece.text as NSString).length
            cursor = NSMaxRange(piece.range)
        }
        return Edit(range: NSRange(location: start, length: end - start),
                    replacement: replacement,
                    selection: NSRange(location: start + firstContent, length: lastContentEnd - firstContent))
    }

    // MARK: Lines

    /// What a selection covers on each line, minus leading block markers and
    /// surrounding whitespace — the part emphasis can wrap. Lines that are
    /// empty after that, or that hold an image, contribute nothing.
    static func contentSegments(of selection: NSRange, in ns: NSString) -> [NSRange] {
        let images = ImageStore.tokens(in: ns as String).map(\.range)
        var out: [NSRange] = []
        var location = selection.location
        repeat {
            var lineStart = 0, contentsEnd = 0, lineEnd = 0
            ns.getLineStart(&lineStart, end: &lineEnd, contentsEnd: &contentsEnd,
                            for: NSRange(location: location, length: 0))
            var lower = max(selection.location, lineStart)
            var upper = min(NSMaxRange(selection), contentsEnd)
            let prefixEnd = lineStart + blockPrefixLength(of: ns.substring(
                with: NSRange(location: lineStart, length: contentsEnd - lineStart)))
            if lower < prefixEnd { lower = prefixEnd }
            while lower < upper, isSpace(ns.character(at: lower)) { lower += 1 }
            while upper > lower, isSpace(ns.character(at: upper - 1)) { upper -= 1 }
            let segment = NSRange(location: lower, length: upper - lower)
            if segment.length > 0, !images.contains(where: { NSIntersectionRange($0, segment).length > 0 }) {
                out.append(segment)
            }
            if lineEnd <= location { break }
            location = lineEnd
        } while location < NSMaxRange(selection)
        return out
    }

    private static let blockPrefix = try! NSRegularExpression(
        pattern: "^[ \\t]*(?:(?:[\u{2610}\u{2611}]|- \\[[ xX]\\]|[-*+]|(?:\\d+\\.)*\\d+[.)]|#{1,6}|>)[ \\t]+)*")

    /// Length of the list, task, heading or quote markers a line starts with.
    static func blockPrefixLength(of line: String) -> Int {
        blockPrefix.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length))?
            .range.length ?? 0
    }

    private static func isSpace(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 }

    // MARK: Is it wrapped?

    /// Where a segment's markers are, if it is wrapped: each side may sit just
    /// outside the segment or just inside it, independently — selecting a
    /// word, the word with its markers, or a line whose closing marker is
    /// inside the selection all count. `whole` spans content plus markers.
    private static func wrapping(of segment: NSRange, in ns: NSString,
                                 _ command: Command) -> (content: NSRange, whole: NSRange)? {
        let m = (command.marker as NSString).length
        let start = segment.location, end = NSMaxRange(segment)
        let leftOutside = start >= m && marks(command, in: ns, at: start - m, run: run(in: ns, endingAt: start))
        let rightOutside = end + m <= ns.length && marks(command, in: ns, at: end, run: run(in: ns, startingAt: end))
        let leftInside = !leftOutside && segment.length >= m
            && marks(command, in: ns, at: start, run: run(in: ns, startingAt: start, limit: end))
        let rightInside = !rightOutside && segment.length >= m
            && marks(command, in: ns, at: end - m, run: run(in: ns, endingAt: end, limit: start))
        guard leftOutside || leftInside, rightOutside || rightInside else { return nil }
        let contentStart = leftInside ? start + m : start
        let contentEnd = rightInside ? end - m : end
        guard contentEnd > contentStart else { return nil }
        return (NSRange(location: contentStart, length: contentEnd - contentStart),
                NSRange(location: leftOutside ? start - m : start,
                        length: (rightOutside ? end + m : end) - (leftOutside ? start - m : start)))
    }

    /// Is there a marker for `command` at `at`? `*` does double duty — one is
    /// italic, two bold, three both — so the whole run of stars is counted,
    /// and italic never mistakes half a bold marker for its own.
    private static func marks(_ command: Command, in ns: NSString, at: Int, run stars: Int) -> Bool {
        switch command {
        case .bold:   return [2, 3].contains(stars)
        case .italic: return [1, 3].contains(stars)
        case .strike: return ns.substring(with: NSRange(location: at, length: 2)) == "~~"
        case .highlight: return ns.substring(with: NSRange(location: at, length: 2)) == "=="
        }
    }

    /// An empty pair around the caret.
    private static func wrapsOutside(_ caret: NSRange, in ns: NSString, _ command: Command) -> Bool {
        let m = (command.marker as NSString).length
        let at = caret.location
        guard at >= m, at + m <= ns.length else { return false }
        return marks(command, in: ns, at: at - m, run: run(in: ns, endingAt: at))
            && marks(command, in: ns, at: at, run: run(in: ns, startingAt: at))
    }

    /// Consecutive `*` immediately before `end`.
    private static func run(in ns: NSString, endingAt end: Int, limit: Int = 0) -> Int {
        var i = end
        while i > limit, ns.character(at: i - 1) == 0x2A { i -= 1 }
        return end - i
    }

    /// Consecutive `*` from `start` on.
    private static func run(in ns: NSString, startingAt start: Int, limit: Int? = nil) -> Int {
        let stop = limit ?? ns.length
        var i = start
        while i < stop, ns.character(at: i) == 0x2A { i += 1 }
        return i - start
    }
}

extension EditorBridge {
    func format(_ command: NoteFormatting.Command) {
        guard let tv = textView as? TaskTextView else { return }
        tv.applyFormatting(command)
    }
}

/// Bold, italic, strikethrough and highlight for the workspace editors
/// (Library, note wall). The deck and floating notes stay bare paper; ⌘B, ⌘I,
/// ⇧⌘X and ⇧⌘H work in every editor.
struct NoteFormattingBar: View {
    let bridge: EditorBridge
    var foreground: Color = .primary

    var body: some View {
        HStack(spacing: 4) {
            button("format.bold", "⌘B", "bold", .bold)
            button("format.italic", "⌘I", "italic", .italic)
            button("format.strike", "⇧⌘X", "strikethrough", .strike)
            button("format.highlight", "⇧⌘H", "highlighter", .highlight)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12)).foregroundStyle(foreground)
        .padding(.horizontal, 10).padding(.vertical, 4)
    }

    private func button(_ title: String, _ shortcut: String, _ symbol: String,
                        _ command: NoteFormatting.Command) -> some View {
        Button { bridge.format(command) } label: {
            Image(systemName: symbol).frame(width: 25, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.text(title) + "  " + shortcut + "\n" + L10n.text("format.scope"))
        .accessibilityLabel(L10n.text(title))
    }
}
