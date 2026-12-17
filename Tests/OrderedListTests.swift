import AppKit
import Foundation

/// Inserting a numbered item mid-list must shift the items below it and their
/// sub-items, so 2, 3, 3.1 become 3, 4, 4.1.
enum OrderedListTests {
    typealias Check = (Bool, String) -> Void

    static func run(check: Check) {
        let doc = "1. a\n2. b\n  2.1. b1\n3. c\n  3.1. c1\n\nafter\n" as NSString
        let start = ("1. a\n" as NSString).length

        let top = OrderedListRenumber.shiftFollowing(in: doc, from: start, inserted: [2])
        check(top?.text == "3. b\n  3.1. b1\n4. c\n  4.1. c1\n",
              "inserting item 2 must shift later items and their sub-items")

        let sub = OrderedListRenumber.shiftFollowing(in: "2. b\n2.1. x\n2.2. y\n3. c\n" as NSString,
                                                     from: ("2. b\n" as NSString).length, inserted: [2, 1])
        check(sub?.text == "2.2. x\n2.3. y\n",
              "inserting a sub-item must only shift its siblings, not the next top-level item")

        let docR = "1. a\n2. b\n  2.1. b1\n3. c\n  3.1. c1\n" as NSString
        let bLine = docR.range(of: "2. b\n")
        let r1 = OrderedListRenumber.removal(deleting: bLine, in: docR)
        check(r1?.wholeLines == true && r1?.threshold == 3 && r1?.parent == [],
              "deleting a whole numbered line removes that item")
        let after = docR.replacingCharacters(in: bLine, with: "") as NSString
        let closed = OrderedListRenumber.shift(in: after, from: bLine.location, parent: [], threshold: 3, delta: -1)
        check(closed?.text == "  2.1. b1\n2. c\n  2.1. c1\n",
              "deleting item 2 must renumber the items below it")

        let body = OrderedListRenumber.removal(deleting: NSRange(location: 3, length: 1), in: docR)
        check(body == nil, "deleting body text keeps the item")

        let end = OrderedListRenumber.shiftFollowing(in: "1. a\n2. b" as NSString, from: 9, inserted: [3])
        check(end == nil, "inserting at the end has nothing to renumber")

        testEditorRenumbersOnDelete(check)
        testRefusedDeleteDoesNotRenumberLater(check)
        testTabAndShiftTabRenumber(check)
        testInsertThenNest(check)
    }

    private static func testTabAndShiftTabRenumber(_ check: Check) {
        let cases: [(name: String, doc: String, on: String, back: Bool, want: String)] = [
            ("Tab closes the gap below",
             "1. a\n2. b\n3. c\n4. d", "b", false,
             "1. a\n  1.1. b\n2. c\n3. d"),
            ("Tab on the last item",
             "1. a\n2. b", "b", false,
             "1. a\n  1.1. b"),
            ("Tab on the first item leaves the rest",
             "1. a\n2. b", "a", false,
             "  1.1. a\n2. b"),
            ("Tab joins existing sub-items",
             "1. a\n  1.1. x\n2. b\n3. c", "b", false,
             "1. a\n  1.1. x\n  1.2. b\n2. c"),
            ("Tab carries sub-items along",
             "1. a\n2. b\n  2.1. b1\n    2.1.1. deep\n  2.2. b2\n3. c\n  3.1. c1", "b", false,
             "1. a\n  1.1. b\n  1.2. b1\n    1.2.1. deep\n  1.3. b2\n2. c\n  2.1. c1"),
            ("Tab on a sub-item closes its siblings",
             "1. a\n  1.1. x\n  1.2. y\n  1.3. z\n2. b", "y", false,
             "1. a\n  1.1. x\n    1.1.1. y\n  1.2. z\n2. b"),
            ("Tab on a first sub-item leaves siblings",
             "1. a\n  1.1. x\n  1.2. y", "x", false,
             "1. a\n    1.1.1. x\n  1.2. y"),
            ("blank line ends the list",
             "1. a\n2. b\n\n3. c", "b", false,
             "1. a\n  1.1. b\n\n3. c"),
            ("plain text ends the list",
             "1. a\n2. b\nnote\n3. c", "b", false,
             "1. a\n  1.1. b\nnote\n3. c"),
            ("paren delimiter is kept",
             "1) a\n2) b\n3) c", "b", false,
             "1) a\n  1.1) b\n2) c"),
            ("Shift+Tab pushes the items below",
             "1. a\n  1.1. b\n2. c\n  2.1. c1", "b", true,
             "1. a\n2. b\n3. c\n  3.1. c1"),
            ("Shift+Tab adopts later siblings",
             "1. a\n  1.1. b\n  1.2. c\n  1.3. d\n2. e", "b", true,
             "1. a\n2. b\n  2.1. c\n  2.2. d\n3. e"),
            ("Shift+Tab keeps earlier siblings",
             "1. a\n  1.1. x\n  1.2. b\n2. c", "b", true,
             "1. a\n  1.1. x\n2. b\n3. c"),
            ("Shift+Tab brings sub-items out",
             "1. a\n  1.1. b\n    1.1.1. b1\n  1.2. c\n2. d", "b", true,
             "1. a\n2. b\n  2.1. b1\n  2.2. c\n3. d"),
            ("Shift+Tab from the third level",
             "1. a\n  1.1. x\n    1.1.1. b\n  1.2. y\n2. c", "b", true,
             "1. a\n  1.1. x\n  1.2. b\n  1.3. y\n2. c"),
            ("top level Shift+Tab does nothing",
             "1. a\n2. b", "b", true,
             "1. a\n2. b"),
        ]
        for c in cases {
            let tv = editor(c.doc)
            let found = (tv.string as NSString).range(of: ". \(c.on)")
            let at = found.location == NSNotFound ? (tv.string as NSString).range(of: ") \(c.on)") : found
            tv.setSelectedRange(NSRange(location: NSMaxRange(at), length: 0))
            if c.back { tv.insertBacktab(nil) } else { tv.insertTab(nil) }
            check(tv.string == c.want, "\(c.name): got \(tv.string.debugDescription)")
        }
    }

    /// Return after item 1 makes a new item 2; Tab turns it into 1.1, so the
    /// items that had just moved down must move back.
    private static func testInsertThenNest(_ check: Check) {
        let original = "1. a\n2. b\n3. c"
        let tv = editor(original)
        tv.setSelectedRange(NSRange(location: 4, length: 0))
        tv.insertNewline(nil)
        check(tv.string == "1. a\n2. \n3. b\n4. c", "Return mid-list: got \(tv.string.debugDescription)")
        tv.insertTab(nil)
        check(tv.string == "1. a\n  1.1. \n2. b\n3. c", "Return then Tab: got \(tv.string.debugDescription)")
        check(tv.selectedRange().location == ("1. a\n  1.1. " as NSString).length,
              "the caret must stay on the new sub-item")
        tv.insertBacktab(nil)
        check(tv.string == "1. a\n2. \n3. b\n4. c", "Shift+Tab must undo the Tab, got \(tv.string.debugDescription)")
    }

    private final class Gate: NSObject, NSTextViewDelegate {
        var allow = true
        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange,
                      replacementString: String?) -> Bool { allow }
    }

    private static func editor(_ text: String) -> TaskTextView {
        let storage = NSTextStorage(string: text)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        let tv = TaskTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), textContainer: container)
        tv.isEditable = true
        tv.allowsUndo = true
        return tv
    }

    /// The whole path a real deletion takes: shouldChangeText, the edit, then
    /// didChangeText closing the gap.
    private static func testEditorRenumbersOnDelete(_ check: Check) {
        let tv = editor("1. a\n2. b\n3. c")
        tv.setSelectedRange((tv.string as NSString).range(of: "2. b\n"))
        tv.delete(nil)
        check(tv.string == "1. a\n2. c", "deleting item 2 in the editor must renumber 3 to 2, got '\(tv.string)'")
    }

    /// A deletion the delegate refuses never happens, so nothing it planned may
    /// renumber the list on the next, unrelated edit.
    private static func testRefusedDeleteDoesNotRenumberLater(_ check: Check) {
        let tv = editor("1. a\n2. b\n3. c")
        let gate = Gate()
        tv.delegate = gate
        gate.allow = false
        tv.setSelectedRange((tv.string as NSString).range(of: "2. b\n"))
        tv.delete(nil)
        check(tv.string == "1. a\n2. b\n3. c", "a refused deletion must leave the text alone")

        gate.allow = true
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        tv.insertText("!", replacementRange: tv.selectedRange())
        check(tv.string == "1. a\n2. b\n3. c!",
              "a refused deletion must not renumber the list on a later edit, got '\(tv.string)'")
        withExtendedLifetime(gate) {}
    }
}
