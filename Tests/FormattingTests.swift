import AppKit
import SwiftUI

enum FormattingTests {
    static func run(check: (Bool, String) -> Void) {
        testToggle(check: check)
        testLinesAndMarkers(check: check)
        testEditingAndUndo(check: check)
        testFormattedNewlines(check: check)
        testFormattingKeepsViewport(check: check)
        testHoverPreview(check: check)
        testInputPanelClicks(check: check)
    }

    /// Apply an edit the way the editor does.
    private static func applying(_ edit: NoteFormatting.Edit, to text: String) -> String {
        (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    private static func testToggle(check: (Bool, String) -> Void) {
        let original = "项目：整理👩🏽‍💻便签，今天完成"
        let selected = (original as NSString).range(of: "整理👩🏽‍💻便签")
        guard let bold = NoteFormatting.toggle(.bold, in: original, selection: selected) else {
            check(false, "bold must produce an edit for Chinese and emoji text"); return
        }
        let wrapped = applying(bold, to: original)
        check(wrapped == "项目：**整理👩🏽‍💻便签**，今天完成", "bold must wrap the selection in **: \(wrapped)")
        check((wrapped as NSString).substring(with: bold.selection) == "整理👩🏽‍💻便签",
              "the same text must stay selected inside the markers")
        check(bold.range == selected, "a one-line toggle must replace only the selection")

        let unwrapped = NoteFormatting.toggle(.bold, in: wrapped, selection: bold.selection)!
        check(applying(unwrapped, to: wrapped) == original, "bold again must unwrap")

        let markersSelected = (wrapped as NSString).range(of: "**整理👩🏽‍💻便签**")
        let viaMarkers = NoteFormatting.toggle(.bold, in: wrapped, selection: markersSelected)!
        check(applying(viaMarkers, to: wrapped) == original, "selecting the markers too must also unwrap")

        // One, two or three stars: italic must not take half of a bold marker.
        let italicOverBold = NoteFormatting.toggle(.italic, in: wrapped, selection: bold.selection)!
        let both = applying(italicOverBold, to: wrapped)
        check(both == "项目：***整理👩🏽‍💻便签***，今天完成", "italic inside bold must make ***: \(both)")
        let inner = (both as NSString).range(of: "整理👩🏽‍💻便签")
        check(applying(NoteFormatting.toggle(.bold, in: both, selection: inner)!, to: both)
              == "项目：*整理👩🏽‍💻便签*，今天完成", "bold off from *** must leave italic")
        check(applying(NoteFormatting.toggle(.italic, in: both, selection: inner)!, to: both) == wrapped,
              "italic off from *** must leave bold")

        let struck = applying(NoteFormatting.toggle(.strike, in: "keep this", selection: NSRange(location: 5, length: 4))!,
                              to: "keep this")
        check(struck == "keep ~~this~~", "strikethrough must wrap in ~~: \(struck)")

        // Emphasis needs text against the markers: whitespace stays outside.
        let spaced = applying(NoteFormatting.toggle(.bold, in: "a  word  b", selection: NSRange(location: 1, length: 8))!,
                              to: "a  word  b")
        check(spaced == "a  **word**  b", "selection whitespace must stay outside the markers: \(spaced)")

        // Nothing selected: an empty pair, caret between; again removes it.
        let pair = NoteFormatting.toggle(.bold, in: "ab", selection: NSRange(location: 1, length: 0))!
        let paired = applying(pair, to: "ab")
        check(paired == "a****b" && pair.selection == NSRange(location: 3, length: 0),
              "an empty selection must insert a pair with the caret inside")
        check(applying(NoteFormatting.toggle(.bold, in: paired, selection: pair.selection)!, to: paired) == "ab",
              "toggling inside an empty pair must remove it")
    }

    private static func testLinesAndMarkers(check: (Bool, String) -> Void) {
        let image = ImageStore.token(id: "sample", width: 120)
        let list = "☐ 待办事项\n- 列表项\n1.1. 编号\n## 标题\n\n\(image)\n普通一行"
        let all = NSRange(location: 0, length: (list as NSString).length)
        let edit = NoteFormatting.toggle(.bold, in: list, selection: all)!
        let bolded = applying(edit, to: list)
        check(bolded == "☐ **待办事项**\n- **列表项**\n1.1. **编号**\n## **标题**\n\n\(image)\n**普通一行**",
              "each line must be wrapped after its list, task or heading marker, images untouched: \(bolded)")
        check(applying(NoteFormatting.toggle(.bold, in: bolded, selection: edit.selection)!, to: bolded) == list,
              "toggling the same lines again must restore them exactly")
        check(Tasks.toMarkdown(bolded).hasPrefix("- [ ] **待办事项**"),
              "a formatted task must still be a task in the synced Markdown")

        let partly = "**done**\nnot yet"
        let mixed = applying(NoteFormatting.toggle(.bold, in: partly,
                                                   selection: NSRange(location: 0, length: (partly as NSString).length))!,
                             to: partly)
        check(mixed == "**done**\n**not yet**", "a mixed selection must wrap only what is not wrapped yet: \(mixed)")

        check(NoteFormatting.toggle(.bold, in: "\n\n", selection: NSRange(location: 0, length: 2)) == nil,
              "a selection with nothing to wrap must not edit")
    }

    private static func makeTextView(_ text: String) -> TaskTextView {
        let storage = NSTextStorage()
        let layout = HidingLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container); storage.addLayoutManager(layout)
        let tv = TaskTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 300), textContainer: container)
        tv.isRichText = false; tv.allowsUndo = true; tv.string = text
        return tv
    }

    private static func testEditingAndUndo(check: (Bool, String) -> Void) {
        _ = NSApplication.shared
        let original = "开头\n中文与表情🙂\n结尾"
        var saved = original
        let tv = makeTextView(saved)
        let window = NSWindow(contentRect: tv.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = tv
        let bridge = EditorBridge(); bridge.textView = tv
        let wrapper = NoteTextView(text: Binding(get: { saved }, set: { saved = $0 }), ink: .textColor,
                                   bridge: bridge, autofocus: false)
        let coordinator = wrapper.makeCoordinator()
        tv.delegate = coordinator; coordinator.attach(to: tv)
        defer { tv.delegate = nil; tv.textStorage?.delegate = nil; window.close() }

        tv.setSelectedRange((original as NSString).range(of: "中文"))
        guard let undo = tv.undoManager else { check(false, "editor must have an undo manager"); return }
        undo.groupsByEvent = false
        undo.beginUndoGrouping(); bridge.format(.bold); undo.endUndoGrouping()
        check(saved == tv.string && tv.string == "开头\n**中文**与表情🙂\n结尾", "formatting must go through autosave")
        undo.undo()
        check(tv.string == original && saved == tv.string, "one undo must restore the text and save it")
        check(tv.selectedRange().length < (original as NSString).length,
              "undo must not leave the whole note selected")
        undo.redo()
        check(tv.string == "开头\n**中文**与表情🙂\n结尾", "redo must reapply the markers once")
        undo.removeAllActions()
        undo.groupsByEvent = true

        let before = tv.string
        tv.isEditable = false; bridge.format(.italic)
        check(tv.string == before, "trash/read-only editors must reject formatting")
    }

    /// The Return-key list handling must not be confused by emphasis markers.
    private static func testFormattedNewlines(check: (Bool, String) -> Void) {
        _ = NSApplication.shared
        for original in ["**加粗**🙂", "☐ **加粗**🙂", "- **加粗**🙂", "1. **加粗**🙂"] {
            var saved = original
            let tv = makeTextView(saved)
            let bridge = EditorBridge(); bridge.textView = tv
            let wrapper = NoteTextView(text: Binding(get: { saved }, set: { saved = $0 }), ink: .textColor,
                                       bridge: bridge, autofocus: false, fontSize: 14)
            let coordinator = wrapper.makeCoordinator()
            tv.delegate = coordinator; coordinator.attach(to: tv)
            tv.setSelectedRange(NSRange(location: tv.string.utf16.count, length: 0))
            tv.insertNewline(nil)
            let prefix = original.hasPrefix("☐") ? "☐ " : original.hasPrefix("- ") ? "- " : original.hasPrefix("1.") ? "2. " : ""
            check(tv.string == original + "\n" + prefix,
                  "Return after a formatted line must continue the list once: \(tv.string.debugDescription)")
            tv.insertText("下一行", replacementRange: tv.selectedRange())
            check(saved == tv.string, "typing after Return must autosave")
            tv.delegate = nil; tv.textStorage?.delegate = nil
        }
    }

    private static func testFormattingKeepsViewport(check: (Bool, String) -> Void) {
        _ = NSApplication.shared
        let original = (1...120).map { "第\($0)段：长便签的内容，调整样式以后仍然留在这里。🙂" }.joined(separator: "\n")
        var saved = original
        let tv = makeTextView(original)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainerInset = NSSize(width: 15, height: 6)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 500, height: 260))
        scroll.hasVerticalScroller = true
        scroll.documentView = tv
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        let bridge = EditorBridge(); bridge.textView = tv
        let wrapper = NoteTextView(text: Binding(get: { saved }, set: { saved = $0 }), ink: .textColor,
                                   bridge: bridge, autofocus: false, fontSize: 14, styleToken: "viewport-14")
        let coordinator = wrapper.makeCoordinator()
        tv.delegate = coordinator; coordinator.attach(to: tv)
        coordinator.parent.styleToken = "viewport-initial"
        coordinator.synchronize(tv)
        window.makeFirstResponder(tv)
        func settleLayout() {
            tv.layoutManager?.ensureLayout(for: tv.textContainer!)
            tv.sizeToFit()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
        defer {
            tv.delegate = nil; tv.textStorage?.delegate = nil
            tv.undoManager?.removeAllActions()
            window.close()
        }
        settleLayout()
        let selected = (tv.string as NSString).range(of: "第100段：长便签的内容")
        tv.setSelectedRange(selected)
        tv.scrollRangeToVisible(selected)
        settleLayout()
        let selectedGlyph = tv.layoutManager!.glyphIndexForCharacter(at: selected.location)
        let selectedY = tv.layoutManager!.lineFragmentRect(forGlyphAt: selectedGlyph, effectiveRange: nil).minY
            + tv.textContainerOrigin.y
        scroll.contentView.scroll(to: NSPoint(x: 0, y: selectedY + 3))
        scroll.reflectScrolledClipView(scroll.contentView)
        let startingY = scroll.contentView.bounds.minY
        check(startingY > 1000, "viewport regression must start well below the top of a long note")
        for command: NoteFormatting.Command in [.bold, .italic, .strike, .strike, .italic, .bold] {
            bridge.format(command)
            coordinator.synchronize(tv)
            settleLayout()
            check(abs(scroll.contentView.bounds.minY - startingY) < 50,
                  "formatting deep in a note must keep the viewport (\(command): \(startingY) -> \(scroll.contentView.bounds.minY))")
            check((tv.string as NSString).substring(with: tv.selectedRange()) == "第100段：长便签的内容",
                  "formatting must keep the selected passage selected")
            check(saved == tv.string, "preserving the viewport must not interfere with autosave")
        }
        check(tv.string == original, "toggling each style on and off must restore the note exactly")
        func passageY() -> CGFloat {
            let range = (tv.string as NSString).range(of: "第100段")
            let layout = tv.layoutManager!
            let glyph = layout.glyphIndexForCharacter(at: range.location)
            return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
                + tv.textContainerOrigin.y - scroll.contentView.bounds.minY
        }
        let beforeBaseFont = passageY()
        coordinator.parent.fontSize = 20
        coordinator.parent.styleToken = "viewport-20"
        coordinator.synchronize(tv)
        settleLayout()
        check(abs(passageY() - beforeBaseFont) < 50,
              "changing the note's base font must keep the same visible passage")
    }

    private static func testHoverPreview(check: (Bool, String) -> Void) {
        var note = Note(body: "整理计划\n加粗内容👩🏽‍💻\n☐ 待办事项\n☑ 已完成\n第四行\n第五行不在悬停卡片内")
        check(Array(note.previewLines.prefix(4)) == ["加粗内容👩🏽‍💻", "☐ 待办事项", "☑ 已完成", "第四行"],
              "hover preview lines must keep Unicode and task state")
        check(note.taskProgress?.done == 1 && note.taskProgress?.total == 2, "hover previews must keep checklist progress")
        note.title = "独立标题"
        check(note.previewLines.first == "整理计划", "custom-title hover cards must keep the first content line")
        check(note.preview == note.previewLines.joined(separator: " "),
              "hover and list previews must use the same visible content")
        let literal = Note(title: "代码便签", body: "if a < b && b > c\n<custom>保留原文</custom>")
        check(literal.previewLines == ["if a < b && b > c", "<custom>保留原文</custom>"],
              "previews must keep literal code and tags as typed")
    }

    private static func testInputPanelClicks(check: (Bool, String) -> Void) {
        let bounds = CGRect(x: -500, y: -200, width: 300, height: 400)
        let picker = EditorInputPanels.Window(bounds: bounds, bundleID: "com.apple.CharacterPaletteIM", alpha: 1)
        let point = CGPoint(x: -400, y: 0)
        check(EditorInputPanels.containsInputClick(targetBundleID: nil, at: point, windows: [picker]),
              "clicking the emoji picker on a secondary display must keep the note open")
        check(EditorInputPanels.containsInputClick(targetBundleID: "com.apple.CharacterPaletteIM", at: point, windows: []),
              "an emoji insertion click must remain recognized after the picker disappears")
        let app = EditorInputPanels.Window(bounds: bounds, bundleID: "com.apple.finder", alpha: 1)
        check(!EditorInputPanels.containsInputClick(targetBundleID: "com.apple.finder", at: point, windows: [app, picker]),
              "a picker covered by another app must not disable outside-click dismissal")
        check(!EditorInputPanels.containsInputClick(targetBundleID: nil, at: .zero, windows: [picker]),
              "clicks outside the picker must still dismiss an unpinned note")
        check(EditorInputPanels.isInputHelper("com.apple.inputmethod.SCIM"), "Chinese input candidates must be treated as editing UI")
        check(!EditorInputPanels.isInputHelper("com.apple.finder"), "ordinary apps must not be exempted from dismissal")
        check(EditorInputPanels.isInputHelper("com.apple.TextInputMenuAgent")
              && !EditorInputPanels.isOpenPanel("com.apple.TextInputMenuAgent"),
              "the menu-bar Input menu is always on screen: a click on it is editing, but it is never an open panel")
        check(EditorInputPanels.isOpenPanel("com.apple.CharacterPaletteIM"), "the character viewer is an open panel")
    }
}
