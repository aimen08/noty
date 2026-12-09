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
