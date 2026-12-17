import AppKit
import Darwin
import SQLite3
import SwiftUI

@main
struct EditorStyleEngineTests {
    private static var failures = 0

    static func main() {
        // The suite creates notes, images and preferences through the app's
        // own stores. Without an isolated directory those are the real ones.
        guard Paths.isolatedDataDir != nil else {
            print("EditorStyleEngineTests: refusing to run without NOTY_DATA_DIR — run ./scripts/test-editor.sh")
            exit(2)
        }
        testSingleCharacterScope()
        testNewlineBoundaries()
        testDistantRangesStayDisjoint()
        testUTF16Ranges()
        testMarkedTextAccumulation()
        testCoordinatorDefersMarkedTextStyling()
        testCoordinatorStylesOnlyAfterCompletedTextChange()
        testScopedMarkdownAndTasks()
        testMarkdownCanBeRemovedIncrementally()
        testMarkdownLinks()
        testStaleLinkAttributesAreCleared()
        testLongNotePlanningStaysLocal()
        testTextDirectionConfiguration()
        testVerticalTabLabelLayout()
        testEdgeTitleColumn()
        testVisibleTabsFitThePanel()
        testEdgeLineSetting()
        testDockIconSetting()
        testHideEdgeTabsWhileDocked()
        testLegacyArchiveDefaultsToAutomaticDirection()
        testTextDirectionDatabaseMigration()
        LocalizationTests.run { check($0, $1) }
        TaskMarkerTests.run { check($0, $1) }
        OrderedListTests.run { check($0, $1) }
        CloudSyncTests.run { check($0, $1) }
        SyncRunnerTests.run { check($0, $1) }
        ImageInteractionTests.run { check($0, $1) }
        testCustomNoteTitleBehavior()
        testOrderedListIndentation()
        PersistenceTests.run { check($0, $1) }
        OrganizationTests.run { check($0, $1) }
        FormattingTests.run { check($0, $1) }
        CodeBlockTests.run { check($0, $1) }
        GlobalSearchTests.run { check($0, $1) }
        testFontSwitchingConsistency()

        guard failures == 0 else {
            fputs("EditorStyleEngineTests: \(failures) failure(s)\n", stderr)
            exit(1)
        }
        print("EditorStyleEngineTests: all checks passed")
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        guard !condition() else { return }
        failures += 1
        fputs("\(file):\(line): failure: \(message)\n", stderr)
    }

    private static func testTextDirectionConfiguration() {
        let source = "English العربية עברית"
        let tv = makeTextView(source)
        let selection = NSRange(location: 4, length: 3)
        tv.setSelectedRange(selection)

        for direction in NoteTextDirection.allCases {
            NoteTextView.applyTextDirection(direction, to: tv)
            _ = EditorStyleEngine.apply(
                to: tv,
                ranges: [NSRange(location: 0, length: (source as NSString).length)],
                revealing: nil,
                ink: .textColor,
                size: 13.5,
                markdownEnabled: true,
                textDirection: direction,
                bodyFont: { NSFont.systemFont(ofSize: $0) },
                isCompletedTask: { _ in false })
            let expectedParagraphDirection: NSWritingDirection =
                direction == .automatic ? .leftToRight : direction.writingDirection
            let expectedParagraphAlignment: NSTextAlignment =
                direction == .automatic ? .left : direction.alignment
            check(tv.baseWritingDirection == expectedParagraphDirection,
                  "text view must apply \(direction.title) as its base writing direction")
            check(tv.alignment == expectedParagraphAlignment,
                  "text view must apply \(direction.title) alignment")
            let paragraph = tv.textStorage?.attribute(.paragraphStyle, at: 0,
                                                       effectiveRange: nil) as? NSParagraphStyle
            check(paragraph?.baseWritingDirection == expectedParagraphDirection,
                  "restyling must preserve \(direction.title) writing direction")
            check(paragraph?.alignment == expectedParagraphAlignment,
                  "restyling must preserve \(direction.title) paragraph alignment")
            check(tv.string == source, "changing direction must not mutate note text")
            check(tv.selectedRange() == selection,
                  "changing direction must preserve the editor selection")
        }

        let mixedParagraphs = "  123 مرحبا بالعالم\n... Hello world\n# שלום עולם"
        let mixed = makeTextView(mixedParagraphs)
        _ = EditorStyleEngine.apply(
            to: mixed,
            ranges: [NSRange(location: 0, length: (mixedParagraphs as NSString).length)],
            revealing: nil,
            ink: .textColor,
            size: 13.5,
            markdownEnabled: true,
            textDirection: .automatic,
            bodyFont: { NSFont.systemFont(ofSize: $0) },
            isCompletedTask: { _ in false })

        // The live wrapper applies this after the initial style pass. Automatic
        // must leave the per-paragraph results intact rather than replacing
        // them with NSTextView's locale-based natural alignment.
        NoteTextView.applyTextDirection(.automatic, to: mixed)

        let ns = mixedParagraphs as NSString
        let arabic = mixed.textStorage?.attribute(.paragraphStyle, at: 0,
                                                   effectiveRange: nil) as? NSParagraphStyle
        let englishLocation = ns.range(of: "Hello").location
        let english = mixed.textStorage?.attribute(.paragraphStyle, at: englishLocation,
                                                    effectiveRange: nil) as? NSParagraphStyle
        let hebrewLocation = ns.range(of: "שלום").location
        let hebrew = mixed.textStorage?.attribute(.paragraphStyle, at: hebrewLocation,
                                                   effectiveRange: nil) as? NSParagraphStyle
        check(arabic?.baseWritingDirection == .rightToLeft && arabic?.alignment == .right,
              "Automatic must resolve an Arabic paragraph from its first strong character")
        check(english?.baseWritingDirection == .leftToRight && english?.alignment == .left,
              "Automatic must resolve an English paragraph from its first strong character")
        check(hebrew?.baseWritingDirection == .rightToLeft && hebrew?.alignment == .right,
              "Automatic must resolve a Hebrew paragraph after neutral Markdown punctuation")
    }

    private static func testVerticalTabLabelLayout() {
        let mixed = VerticalLabelLayout.runs(for: "中文 Note 2")
        check(mixed == [
            VerticalLabelRun(text: "中", orientation: .upright),
            VerticalLabelRun(text: "文", orientation: .upright),
            VerticalLabelRun(text: " Note 2", orientation: .rotated)
        ], "mixed tab titles must keep CJK glyphs upright and group Latin runs: \(mixed)")

        check(VerticalLabelLayout.isUpright("日"),
              "Japanese characters must use upright vertical presentation")
        check(VerticalLabelLayout.isUpright("한"),
              "Hangul characters must use upright vertical presentation")
        check(VerticalLabelLayout.isUpright("🙂"),
              "emoji must use upright vertical presentation")
        check(!VerticalLabelLayout.isUpright("A"),
              "Latin letters must remain in rotated runs")
        check(!VerticalLabelLayout.isUpright("2"),
              "Arabic numerals must remain in rotated runs")

        let cjkHeight = DeckGeom.verticalLabelHeight("中文")
        check(cjkHeight >= DeckGeom.tabGlyphAdvance * 2,
              "vertical CJK measurement must reserve one advance per character")

        let fitted = VerticalLabelLayout.fittingRuns(
            for: "中文标题", maxAdvance: DeckGeom.tabGlyphAdvance * 2.5)
        check(fitted.last?.text == "…",
              "a squeezed vertical title must end with an ellipsis")
        check(fitted.reduce(0) { $0 + $1.advance } <= DeckGeom.tabGlyphAdvance * 2.5,
              "fitted vertical title must stay within its strip")
    }

    /// #59: Visible tabs may ask for more tabs than a short panel can hold at a
    /// large deck size; the fan folds the rest into "+N" instead of running off
    /// the screen, and never shows fewer than the old fixed five.
    private static func testVisibleTabsFitThePanel() {
        let savedScale = Settings.deckScale
        defer { Settings.deckScale = savedScale }
        Settings.deckScale = 1.0
        check(DeckGeom.fanLimit(preferred: 12, total: 20, panelHeight: 1100, style: .tabs) == 12,
              "a tall panel shows every tab the setting asks for")
        check(DeckGeom.fanLimit(preferred: 5, total: 20, panelHeight: 1100, style: .tabs) == 5,
              "the default is unchanged")

        Settings.deckScale = Settings.deckScaleRange.upperBound
        let short: CGFloat = 900
        let limit = DeckGeom.fanLimit(preferred: 12, total: 20, panelHeight: short, style: .tabs)
        check(limit < 12 && limit >= Settings.defaultFanLimit,
              "a short panel at the largest size lowers the limit, but not below five (got \(limit))")
        let lay = DeckGeom.layout(panelHeight: short, count: limit, hasMore: true, style: .tabs)
        check(CGFloat(limit) * lay.pitch + DeckGeom.tabLap
              <= short * DeckGeom.heightBudget - DeckGeom.moreTabHeight - DeckGeom.tabGap + 0.5,
              "the lowered limit fits the panel's tab budget")
        check(DeckGeom.fanLimit(preferred: 4, total: 20, panelHeight: 100, style: .tabs) == 4,
              "a limit at or under five is never lowered")
        check(DeckGeom.fanLimit(preferred: 12, total: 3, panelHeight: short, style: .tabs) == 12,
              "a deck with few notes keeps the setting; there is nothing to fold")
    }

    /// #55: the dashed edge line can be turned off; it stays on by default.
    private static func testEdgeLineSetting() {
        let saved = Settings.deckEdgeLine
        defer { Settings.deckEdgeLine = saved }
        // Each test run starts from a fresh isolated defaults suite.
        check(Settings.deckEdgeLine, "the dashed edge line is on by default")
        let deck = DeckModel()
        check(deck.edgeLine, "a new deck draws the edge line by default")
        Settings.deckEdgeLine = false
        deck.syncPreferences()
        check(!deck.edgeLine, "turning the setting off reaches every deck")
    }

    /// #53: a workspace window takes a Dock icon unless the setting is off; a
    /// floating note in native full screen still needs one to own a Space.
    private static func testDockIconSetting() {
        func dock(titled: Bool = true, floating: Bool = false, fullScreen: Bool = false,
                  main: Bool = true, setting: Bool) -> Bool {
            AppWindows.needsDock(titled: titled, floatingNote: floating, fullScreen: fullScreen,
                                 canBecomeMain: main, showDockIcon: setting)
        }
        check(dock(setting: true), "Settings or All Notes takes the Dock icon by default")
        check(!dock(setting: false), "with the setting off, a workspace window does not")
        check(dock(floating: true, fullScreen: true, setting: false),
              "a full-screen floating note keeps the icon, which its Space needs")
        check(!dock(floating: true, setting: true), "a floating note on the desktop never takes it")
        check(!dock(titled: false, setting: true), "the borderless deck never takes it")
        check(!dock(main: false, setting: true), "the search panel never takes it")
    }

    private static func testEdgeTitleColumn() {
        let notes = [
            EdgeTitleNote(id: "a", title: "Alpha"),
            EdgeTitleNote(id: "b", title: "Bravo"),
            EdgeTitleNote(id: "c", title: "中文"),
        ]
        let roomy = DeckGeom.pitchMax * 6
        let off = EdgeTitleColumn.layout(notes: notes, currentID: "b",
                                         height: roomy, enabled: false)
        check(off.slots == [EdgeTitleSlot(id: "b", highlighted: true, height: roomy)]
              && !off.scrolls,
              "a closed title column keeps only the open note at full height")

        let on = EdgeTitleColumn.layout(notes: notes, currentID: "b",
                                        height: roomy, enabled: true)
        check(on.slots.map(\.id) == ["a", "b", "c"] && !on.scrolls,
              "an open title column lists every note in order")
        check(on.slots.map(\.highlighted) == [false, true, false],
              "only the open note is highlighted")
        let sum = on.slots.reduce(0) { $0 + $1.height }
        check(abs(sum - roomy) < 0.01, "fitted titles must fill the column, sum \(sum)")
        check(zip(on.slots, notes).allSatisfy { slot, note in
            slot.height + 0.01 >= EdgeTitleColumn.stripHeight(for: note.title)
        }, "sharing leftover space must not squeeze a title below its strip")

        let tight = EdgeTitleColumn.layout(notes: notes, currentID: "a",
                                           height: DeckGeom.pitchMin * 2, enabled: true)
        check(tight.scrolls && tight.slots.map(\.height) == notes.map {
            EdgeTitleColumn.stripHeight(for: $0.title)
        }, "titles that do not fit keep their own strips and scroll")
        check(tight.slots.map(\.highlighted) == [true, false, false],
              "the open note stays highlighted while the column scrolls")

        let missing = EdgeTitleColumn.layout(notes: notes, currentID: "gone",
                                             height: roomy, enabled: true)
        check(missing.slots.allSatisfy { !$0.highlighted },
              "a note that is not in the column is not highlighted")

        let alone = EdgeTitleColumn.layout(
            notes: [EdgeTitleNote(id: "a", title: String(repeating: "Long ", count: 40))],
            currentID: "a", height: roomy, enabled: true)
        check(alone.slots.count == 1 && !alone.scrolls
              && abs(alone.slots[0].height - roomy) < 0.01
              && alone.slots[0].highlighted,
              "one long title still fills the column")
    }

    private static func testHideEdgeTabsWhileDocked() {
        let deck = DeckModel()
        deck.hideEdgeTabs = false
        deck.state = .expanded("a")
        check(!deck.edgeTabsHidden, "edge tabs stay while the preference is off")
        check(deck.showsEdgeColumn(panelTallerThanStack: false, showsActions: false),
              "the column stays while tab cards are showing")

        deck.hideEdgeTabs = true
        deck.state = .rest
        check(!deck.edgeTabsHidden, "edge tabs stay while the deck is at rest")
        check(!deck.showsEdgeColumn(panelTallerThanStack: false, showsActions: true),
              "the column stays down when the fan is closed and the panel is short")
        deck.state = .fan
        check(!deck.edgeTabsHidden, "edge tabs stay while the deck is only fanned open")

        deck.state = .expanded("a")
        check(deck.edgeTabsHidden, "edge tabs hide while a docked note is showing")
        check(deck.showsEdgeColumn(panelTallerThanStack: false, showsActions: true),
              "the new-note and settings buttons stay while edge tabs are hidden")
        check(!deck.showsEdgeColumn(panelTallerThanStack: false, showsActions: false),
              "the column leaves when edge tabs and action buttons are both hidden")

        deck.detachingID = "a"
        check(!deck.edgeTabsHidden, "edge tabs return as soon as the note is pulled off the edge")
        check(deck.showsEdgeColumn(panelTallerThanStack: false, showsActions: false),
              "pulling the note off the edge brings the tab column back")

        deck.detachingID = nil
        check(deck.edgeTabsHidden, "edge tabs hide again once the note is docked")
    }

    private struct LegacyStickyNote: Codable {
        var id = "legacy"
        var title = ""
        var body = "مرحبا"
        var color = 0
        var colorName = "Lemon"
        var created = Date(timeIntervalSince1970: 1)
        var modified = Date(timeIntervalSince1970: 2)
        var archived = false
        var order = 0.0
    }

    private static func testLegacyArchiveDefaultsToAutomaticDirection() {
        do {
            let data = try JSONEncoder().encode(LegacyStickyNote())
            let decoded = try JSONDecoder().decode(StickyNote.self, from: data)
            check(decoded.textDirection == nil,
                  "archives created before direction support must still decode")
            check(decoded.note.textDirection == .automatic,
                  "legacy archives must import with automatic direction")
        } catch {
            check(false, "legacy archive decoding failed: \(error)")
        }
    }

    private static func testTextDirectionDatabaseMigration() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("noty-migration-\(UUID().uuidString)", isDirectory: true)
        let url = directory.appendingPathComponent("notes.db")
        do {
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }

            var db: OpaquePointer?
            guard sqlite3_open(url.path, &db) == SQLITE_OK else {
                check(false, "test database must open")
                return
            }
            let legacySchema = """
            CREATE TABLE notes (
              id TEXT PRIMARY KEY, title TEXT NOT NULL DEFAULT '', body BLOB NOT NULL,
              color INTEGER NOT NULL DEFAULT 0, created REAL NOT NULL,
              modified REAL NOT NULL, archived INTEGER NOT NULL DEFAULT 0,
              sort_order REAL NOT NULL DEFAULT 0, pinned INTEGER NOT NULL DEFAULT 0
            );
            """
            check(sqlite3_exec(db, legacySchema, nil, nil, nil) == SQLITE_OK,
                  "legacy schema setup must succeed")
            sqlite3_close(db)

            let migratedStore = Store(dbURL: url)
            _ = migratedStore

            db = nil
            guard sqlite3_open(url.path, &db) == SQLITE_OK else {
                check(false, "migrated database must reopen")
                return
            }
            defer { sqlite3_close(db) }

            check(sqlite3_exec(db,
                               "INSERT INTO notes (id,body,created,modified) VALUES ('legacy',X'00',1,1);",
                               nil, nil, nil) == SQLITE_OK,
                  "rows written after migration must receive the direction default")
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db,
                                     "SELECT text_direction FROM notes WHERE id='legacy';",
                                     -1, &statement, nil) == SQLITE_OK else {
                check(false, "migrated direction column must be queryable")
                return
            }
            defer { sqlite3_finalize(statement) }
            check(sqlite3_step(statement) == SQLITE_ROW,
                  "migrated database must return the inserted row")
            let raw = sqlite3_column_text(statement, 0).map { String(cString: $0) }
            check(raw == NoteTextDirection.automatic.rawValue,
                  "existing databases must default migrated notes to automatic direction")
        } catch {
            check(false, "migration test setup failed: \(error)")
        }
    }

    private static func testSingleCharacterScope() {
        let text = "alpha\nbeta gamma\ndelta\n" as NSString
        let edit = NSRange(location: text.range(of: "gamma").location + 2, length: 1)
        let ranges = EditorStyleEngine.affectedLineRanges(for: [edit], in: text)
        let expected = text.lineRange(for: edit)
        check(ranges == [expected], "a character edit must style only its line")
    }

    private static func testNewlineBoundaries() {
        let inserted = "alpha\nbeta" as NSString
        let insertion = NSRange(location: 5, length: 1)
        let insertedRanges = EditorStyleEngine.affectedLineRanges(for: [insertion], in: inserted)
        check(insertedRanges == [NSRange(location: 0, length: inserted.length)],
              "newline insertion must include both resulting lines")

        let deleted = "alphabeta\nend" as NSString
        let deletion = NSRange(location: 5, length: 0)
        let deletedRanges = EditorStyleEngine.affectedLineRanges(for: [deletion], in: deleted)
        check(deletedRanges == [deleted.lineRange(for: deletion)],
              "newline deletion must include the merged line")
    }

    private static func testDistantRangesStayDisjoint() {
        let text = "first\nsecond\nthird\nfourth\n" as NSString
        let first = NSRange(location: text.range(of: "first").location + 2, length: 1)
        let fourth = NSRange(location: text.range(of: "fourth").location + 2, length: 1)
        let ranges = EditorStyleEngine.affectedLineRanges(for: [first, fourth], in: text)
        check(ranges.count == 2, "distant edited lines must not absorb untouched lines")
        check(NSMaxRange(ranges[0]) <= ranges[1].location,
              "distant planned ranges must remain ordered and disjoint")
    }

    private static func testUTF16Ranges() {
        let text = "😀 emoji\n中文输入\nlast" as NSString
        let cjk = text.range(of: "输")
        let ranges = EditorStyleEngine.affectedLineRanges(for: [cjk], in: text)
        check(ranges.count == 1, "CJK edit must produce one line range")
        check(ranges.allSatisfy { $0.location >= 0 && NSMaxRange($0) <= text.length },
              "emoji/CJK ranges must stay inside UTF-16 storage bounds")
        check(EditorStyleEngine.lineRange(containing: Int.max, in: text).location <= text.length,
              "out-of-bounds caret locations must clamp to EOF")
    }

    private static func testMarkedTextAccumulation() {
        let text = "compose 中文 here" as NSString
        var edits = EditorEditAccumulator()
        edits.record(NSRange(location: 8, length: 1))
        check(edits.consume(in: text, hasMarkedText: true).isEmpty,
              "marked text must not release style ranges")
        check(edits.hasPendingEdits, "marked text must retain its dirty range")
        edits.record(NSRange(location: 8, length: 2))
        let committed = edits.consume(in: text, hasMarkedText: false)
        check(!committed.isEmpty, "composition commit must release accumulated ranges")
        check(!edits.hasPendingEdits, "composition commit must clear accumulated ranges")
    }

    private final class TextBox {
        var value: String
        init(_ value: String) { self.value = value }
    }

    private static func testCoordinatorDefersMarkedTextStyling() {
        _ = NSApplication.shared
        let box = TextBox("prefix ")
        let binding = Binding<String>(get: { box.value }, set: { box.value = $0 })
        let parent = NoteTextView(text: binding,
                                  ink: .textColor,
                                  bridge: EditorBridge(),
                                  autofocus: false,
                                  fontSize: 13.5,
                                  markdownEnabled: true)
        let coordinator = NoteTextView.Coordinator(parent)
        let tv = makeTaskTextView(box.value)
        tv.delegate = coordinator
        coordinator.attach(to: tv)
        tv.setSelectedRange(NSRange(location: tv.string.utf16.count, length: 0))

        tv.setMarkedText("zhongwen",
                         selectedRange: NSRange(location: 8, length: 0),
                         replacementRange: NSRange(location: NSNotFound, length: 0))
        check(tv.hasMarkedText(), "AppKit test setup must create a marked range")
        let marked = tv.markedRange()
        check(marked.location != NSNotFound && marked.length > 0,
              "marked-text setup must expose a valid UTF-16 range")
        guard marked.location != NSNotFound, marked.length > 0,
              let storage = tv.textStorage else { return }

        storage.addAttribute(.notyHidden, value: true, range: marked)
        let compositionSelection = tv.selectedRange()
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: tv))
        check(tv.hasMarkedText(), "coordinator must not commit an active composition")
        check(tv.markedRange() == marked, "coordinator must not move the marked range")
        check(tv.selectedRange() == compositionSelection,
              "coordinator must not move selection during composition")
        check(storage.attribute(.notyHidden, at: marked.location,
                                effectiveRange: nil) != nil,
              "coordinator must not run styling while marked text exists")

        tv.unmarkText()
        let committedSelection = tv.selectedRange()
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: tv))
        check(!tv.hasMarkedText(), "composition must be committed before deferred styling")
        check(tv.selectedRange() == committedSelection,
              "deferred styling must preserve the committed caret")
        check(storage.attribute(.notyHidden, at: marked.location,
                                effectiveRange: nil) == nil,
              "composition commit must process the accumulated dirty range")
        check(box.value == tv.string, "committed marked text must reach the SwiftUI binding")
    }

    private static func testCoordinatorStylesOnlyAfterCompletedTextChange() {
        _ = NSApplication.shared
        let box = TextBox("")
        let binding = Binding<String>(get: { box.value }, set: { box.value = $0 })
        let parent = NoteTextView(text: binding,
                                  ink: .textColor,
                                  bridge: EditorBridge(),
                                  autofocus: false,
                                  fontSize: 13.5,
                                  markdownEnabled: true)
        let coordinator = NoteTextView.Coordinator(parent)
        let tv = makeTaskTextView("")
        tv.delegate = coordinator
        coordinator.attach(to: tv)
        guard let storage = tv.textStorage else {
            check(false, "test text view must have text storage")
            return
        }

        let firstInput = "测试"
        let inserted = NSRange(location: 0, length: (firstInput as NSString).length)
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: firstInput)
        storage.addAttribute(.notyHidden, value: true, range: inserted)
        tv.setSelectedRange(NSRange(location: inserted.length, length: 0))

        coordinator.textViewDidChangeSelection(
            Notification(name: NSTextView.didChangeSelectionNotification, object: tv))
        check(storage.attribute(.notyHidden, at: 0, effectiveRange: nil) != nil,
              "selection changes during an edit must not style the unfinished TextKit state")

        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: tv))
        check(storage.attribute(.notyHidden, at: 0, effectiveRange: nil) == nil,
              "the completed text-change notification must reveal first-line input")
        check(box.value == firstInput, "first-line input must reach the SwiftUI binding")
        check(Note.derivedTitle(from: box.value) == firstInput,
              "visible first-line input and the derived title must use the same source")

        for token in ["\n", "第", "二", "行", "\n", "第", "三", "行"] {
            let end = storage.length
            storage.replaceCharacters(in: NSRange(location: end, length: 0), with: token)
            tv.setSelectedRange(NSRange(location: storage.length, length: 0))
            coordinator.textViewDidChangeSelection(
                Notification(name: NSTextView.didChangeSelectionNotification, object: tv))
            coordinator.textDidChange(
                Notification(name: NSText.didChangeNotification, object: tv))
        }
        check(box.value == "测试\n第二行\n第三行",
              "rapid early-line edits must all reach the SwiftUI binding")

        guard let layout = tv.layoutManager, let container = tv.textContainer else {
            check(false, "test text view must have a TextKit layout stack")
            return
        }
        layout.ensureLayout(for: container)
        let visibleCharacters = NSRange(location: 0, length: storage.length)
        let glyphs = layout.glyphRange(forCharacterRange: visibleCharacters,
                                       actualCharacterRange: nil)
        check(glyphs.length >= 8, "the first three lines must all generate glyphs")
        for index in glyphs.location..<NSMaxRange(glyphs) {
            check(!layout.propertyForGlyph(at: index).contains(.null),
                  "early-line input glyphs must not retain the hidden-marker property")
        }
    }

    private static func testScopedMarkdownAndTasks() {
        let source = "plain\n# Heading\n**bold** *italic* `code` ~~gone~~\n> quote\n- bullet\n☑ done\noutside"
        let text = source as NSString
        let tv = makeTextView(source)
        guard let storage = tv.textStorage else {
            check(false, "test text view must have text storage")
            return
        }

        let styledStart = text.range(of: "# Heading").location
        let taskLine = text.lineRange(for: text.range(of: "☑ done"))
        let styled = NSRange(location: styledStart, length: NSMaxRange(taskLine) - styledStart)
        let outside = text.range(of: "outside")
        storage.addAttribute(.backgroundColor, value: NSColor.systemRed, range: outside)
        let selection = NSRange(location: text.range(of: "bold").location + 2, length: 0)
        tv.setSelectedRange(selection)

        let active = text.lineRange(for: text.range(of: "plain"))
        let original = tv.string
        let applied = apply(to: tv, ranges: [styled], revealing: active, markdown: true)

        check(applied == [styled], "style engine must report the scoped range it applied")
        check(tv.string == original, "styling must not mutate plain-text source")
        check(tv.selectedRange() == selection, "styling must not rewrite selection")
        check((storage.attribute(.backgroundColor, at: outside.location,
                                 effectiveRange: nil) as? NSColor) == NSColor.systemRed,
              "styling must not alter attributes outside its range")

        let heading = text.range(of: "Heading")
        let headingFont = storage.attribute(.font, at: heading.location,
                                            effectiveRange: nil) as? NSFont
        check((headingFont?.pointSize ?? 0) > 13.5, "heading must retain its larger font")

        let bold = text.range(of: "bold")
        let boldFont = storage.attribute(.font, at: bold.location,
                                         effectiveRange: nil) as? NSFont
        check(boldFont?.fontDescriptor.symbolicTraits.contains(.bold) == true,
              "bold Markdown must retain a bold font")

        let italic = text.range(of: "italic")
        check(storage.attribute(.obliqueness, at: italic.location,
                                effectiveRange: nil) != nil,
              "italic Markdown must retain obliqueness")

        let code = text.range(of: "code")
        check(storage.attribute(.backgroundColor, at: code.location,
                                effectiveRange: nil) != nil,
              "code Markdown must retain its background")

        let gone = text.range(of: "gone")
        check(storage.attribute(.strikethroughStyle, at: gone.location,
                                effectiveRange: nil) != nil,
              "strikethrough Markdown must retain its decoration")
        check(storage.attribute(.strikethroughStyle, at: taskLine.location,
                                effectiveRange: nil) != nil,
              "completed tasks must remain struck through")

        let openingBoldMarker = text.range(of: "**bold").location
        check(storage.attribute(.notyHidden, at: openingBoldMarker,
                                effectiveRange: nil) != nil,
              "Markdown markers outside the caret line must stay hidden")

        let headingMarker = text.range(of: "# Heading").location
        check(storage.attribute(.notyHidden, at: headingMarker,
                                effectiveRange: nil) != nil,
              "Heading prefix '# ' must be hidden outside active caret line to avoid left offset")
        check(storage.attribute(.notyHidden, at: headingMarker + 1,
                                effectiveRange: nil) != nil,
              "Heading trailing space after '#' must also be hidden outside active line")
    }
    private static func testMarkdownCanBeRemovedIncrementally() {
        let source = "**bold**\nplain"
        let text = source as NSString
        let tv = makeTextView(source)
        let line = text.lineRange(for: text.range(of: "bold"))
        _ = apply(to: tv, ranges: [line], revealing: nil, markdown: true)
        check(tv.textStorage?.attribute(.notyHidden, at: 0, effectiveRange: nil) != nil,
              "setup must add hidden Markdown markers")
        _ = apply(to: tv, ranges: [line], revealing: nil, markdown: false)
        check(tv.textStorage?.attribute(.notyHidden, at: 0, effectiveRange: nil) == nil,
              "turning Markdown off must remove hidden markers in the styled range")
    }

    private static func testMarkdownLinks() {
        let source = "see [the repo](https://github.com/aimen08/noty) here\nplain"
        let text = source as NSString
        let tv = makeTextView(source)
        guard let storage = tv.textStorage else {
            check(false, "test text view must have text storage")
            return
        }

        let line = text.lineRange(for: text.range(of: "repo"))
        _ = apply(to: tv, ranges: [line], revealing: nil, markdown: true)

        let label = text.range(of: "the repo")
        check(storage.attribute(.underlineStyle, at: label.location,
                                effectiveRange: nil) != nil,
              "a link label must be underlined")
        let target = storage.attribute(.link, at: label.location, effectiveRange: nil) as? URL
        check(target?.absoluteString == "https://github.com/aimen08/noty",
              "a link label must carry its destination")

        check(storage.attribute(.notyHidden, at: text.range(of: "[the").location,
                                effectiveRange: nil) != nil,
              "the opening bracket must be hidden off the caret line")
        check(storage.attribute(.notyHidden, at: text.range(of: "github").location,
                                effectiveRange: nil) != nil,
              "the URL must be hidden off the caret line")
        check(storage.attribute(.notyHidden, at: label.location,
                                effectiveRange: nil) == nil,
              "the label itself must never be hidden")

        _ = apply(to: tv, ranges: [line], revealing: line, markdown: true)
        check(storage.attribute(.notyHidden, at: text.range(of: "github").location,
                                effectiveRange: nil) == nil,
              "the caret line must reveal the URL so it can be edited")

        // A note is text, and text can name any scheme. Only the three we open
        // ever become clickable.
        let hostile = "[run](javascript:alert(1)) and [file](file:///etc/passwd)"
        let hostileText = hostile as NSString
        let hostileView = makeTextView(hostile)
        _ = apply(to: hostileView, ranges: [NSRange(location: 0, length: hostileText.length)],
                  revealing: nil, markdown: true)
        check(hostileView.textStorage?.attribute(
                .link, at: hostileText.range(of: "run").location, effectiveRange: nil) == nil,
              "a javascript: link must be styled but never clickable")
        check(hostileView.textStorage?.attribute(
                .link, at: hostileText.range(of: "file").location, effectiveRange: nil) == nil,
              "a file: link must be styled but never clickable")
        check(EditorStyleEngine.openableURL("mailto:someone@example.com") != nil,
              "mailto must stay openable")
    }

    private static func testStaleLinkAttributesAreCleared() {
        // Styling is line-scoped: nothing else will ever come back to this line
        // to tidy up, so breaking the syntax has to clear the attributes itself.
        let tv = makeTextView("[label](https://example.com)\nplain")
        guard let storage = tv.textStorage else {
            check(false, "test text view must have text storage")
            return
        }
        let whole = NSRange(location: 0, length: (tv.string as NSString).length)
        let line = (tv.string as NSString).lineRange(for: NSRange(location: 0, length: 0))
        _ = apply(to: tv, ranges: [line], revealing: nil, markdown: true)
        check(storage.attribute(.link, at: 1, effectiveRange: nil) != nil,
              "setup must produce a link")

        storage.replaceCharacters(in: whole, with: "label https://example.com\nplain")
        let broken = (tv.string as NSString).lineRange(for: NSRange(location: 0, length: 0))
        _ = apply(to: tv, ranges: [broken], revealing: nil, markdown: true)
        check(storage.attribute(.link, at: 0, effectiveRange: nil) == nil,
              "breaking the syntax must clear .link")
        check(storage.attribute(.underlineStyle, at: 0, effectiveRange: nil) == nil,
              "breaking the syntax must clear the underline")
    }

    private static func testLongNotePlanningStaysLocal() {
        let line = "a moderately long line of note text\n"
        let source = String(repeating: line, count: 20_000)
        let text = source as NSString
        let edit = NSRange(location: text.length / 2, length: 1)
        let ranges = EditorStyleEngine.affectedLineRanges(for: [edit], in: text)
        let processed = ranges.reduce(0) { $0 + $1.length }
        check(processed <= line.utf16.count * 2,
              "single-character work in a long note must stay paragraph-local")
        check(processed * 1_000 < text.length,
              "long-note planning must not approach full-document work")
    }

    private static func testCustomNoteTitleBehavior() {
        var note = Note()
        check(note.displayTitle == "New note", "empty note without custom title must display 'New note'")
        check(!note.hasCustomTitle, "default note should not have custom title")

        note.body = "First line of body\nSecond line"
        check(note.displayTitle == "First line of body", "note without custom title should derive title from first line")
        check(note.preview == "Second line", "note without custom title should skip first line in preview")

        note.title = "Explicit Custom Title"
        check(note.hasCustomTitle, "note with non-empty title should have custom title")
        check(note.displayTitle == "Explicit Custom Title", "custom title must override derived title")
        check(note.preview == "First line of body Second line", "note with custom title must include first line in preview")

        // Single-line note with custom title
        let singleLineNote = Note(title: "Custom Title", body: "Only one line of body")
        check(singleLineNote.hasCustomTitle, "single-line note should have custom title")
        check(singleLineNote.preview == "Only one line of body", "single-line note with custom title must show body in preview")

        // Clearing custom title restores derived title
        note.title = ""
        check(!note.hasCustomTitle, "cleared title should not be marked as custom")
        check(note.displayTitle == "First line of body", "clearing title must restore auto-derived title")
        check(note.preview == "Second line", "clearing title must restore preview skipping first line")
    }

    private static func testOrderedListIndentation() {
        let tv1 = makeTaskTextView("1. First\n2. ")
        tv1.setSelectedRange(NSRange(location: (tv1.string as NSString).length, length: 0))
        tv1.insertTab(nil)
        check(tv1.string == "1. First\n  1.1. ", "Tab on '2. ' under '1.' should become '  1.1. ', got '\(tv1.string)'")

        tv1.insertBacktab(nil)
        check(tv1.string == "1. First\n2. ", "Shift+Tab on '  1.1. ' should revert to '2. ', got '\(tv1.string)'")

        let tv2 = makeTaskTextView("1. First\n2. Second\n3. ")
        tv2.setSelectedRange(NSRange(location: (tv2.string as NSString).length, length: 0))
        tv2.insertTab(nil)
        check(tv2.string == "1. First\n2. Second\n  2.1. ", "Tab on '3. ' under '2.' should become '  2.1. ', got '\(tv2.string)'")

        let tv3 = makeTaskTextView("1. First\n  1.1. Sub 1\n  1.2. ")
        tv3.setSelectedRange(NSRange(location: (tv3.string as NSString).length, length: 0))
        tv3.insertTab(nil)
        check(tv3.string == "1. First\n  1.1. Sub 1\n    1.1.1. ", "Tab on '  1.2. ' under '1.1.' should become '    1.1.1. ', got '\(tv3.string)'")

        let tv4 = makeTaskTextView("1. First\n  1.1. Sub 1\n  1.2. Sub 2\n  1.3. ")
        tv4.setSelectedRange(NSRange(location: (tv4.string as NSString).length, length: 0))
        tv4.insertTab(nil)
        check(tv4.string == "1. First\n  1.1. Sub 1\n  1.2. Sub 2\n    1.2.1. ", "Tab on '  1.3. ' under '1.2.' should become '    1.2.1. ', got '\(tv4.string)'")

        let tv5 = makeTaskTextView("1. First\n  1.1. Sub 1\n  1.2. Sub 2\n    1.2.1. Deep\n    1.2.2. ")
        tv5.setSelectedRange(NSRange(location: (tv5.string as NSString).length, length: 0))
        tv5.insertBacktab(nil)
        check(tv5.string == "1. First\n  1.1. Sub 1\n  1.2. Sub 2\n    1.2.1. Deep\n  1.3. ", "Shift+Tab on '    1.2.2. ' should revert to '  1.3. ', got '\(tv5.string)'")

        let tv6 = makeTaskTextView("1. First")
        tv6.setSelectedRange(NSRange(location: (tv6.string as NSString).length, length: 0))
        tv6.insertNewline(nil)
        check(tv6.string == "1. First\n2. ", "Newline after '1. First' should produce '2. ', got '\(tv6.string)'")
        tv6.insertTab(nil)
        check(tv6.string == "1. First\n  1.1. ", "Tab on '2. ' after newline should become '  1.1. ', got '\(tv6.string)'")

        let tv7 = makeTaskTextView("Plain text")
        tv7.setSelectedRange(NSRange(location: (tv7.string as NSString).length, length: 0))
        tv7.insertTab(nil)
        check(tv7.string == "Plain text  ", "Tab on plain text should insert 2 spaces, got '\(tv7.string)'")

        // Shift+Tab with the caret inside the indent must keep it on that line,
        // not step back into the one above.
        let tv8 = makeTaskTextView("abc\n  foo")
        tv8.setSelectedRange(NSRange(location: 4, length: 0))
        tv8.insertBacktab(nil)
        check(tv8.string == "abc\nfoo", "Shift+Tab should outdent '  foo', got '\(tv8.string)'")
        check(tv8.selectedRange().location == 4,
              "Shift+Tab caret must stay on its line, got \(tv8.selectedRange().location)")
    }

    private static func testFontSwitchingConsistency() {
        // 1. Picker tags across curated + system sections must be unique and resolvable.
        let curatedTags = Ink.faces.map(\.body)
        let systemTags = Ink.systemFontChoices.map(\.postScript)
        let allTags = curatedTags + systemTags
        check(Set(allTags).count == allTags.count,
              "curated and system font picker tags must not collide")
        for choice in Ink.systemFontChoices {
            check(NSFont(name: choice.postScript, size: 12) != nil,
                  "system font choice \(choice.family) (\(choice.postScript)) must resolve to an NSFont")
        }

        // 2. preferredMember picks upright Regular over Bold/Italic when present.
        let syntheticMembers: [(postScript: String, displayName: String)] = [
            ("Georgia-Bold", "Bold"),
            ("Georgia-Italic", "Italic"),
            ("Georgia", "Regular"),
        ]
        check(Ink.preferredMember(in: syntheticMembers) == "Georgia",
              "preferredMember should prefer upright Regular over Bold/Italic")

        // 3. Settings font/size/markdown changes propagate to NoteAppearance, DeckModel, and SettingsModel.
        let savedFont = Settings.noteFontName
        let savedSize = Settings.noteFontSize
        let savedMarkdown = Settings.markdownStyling
        defer {
            Settings.noteFontName = savedFont
            Settings.noteFontSize = savedSize
            Settings.markdownStyling = savedMarkdown
        }

        let deck = DeckModel()
        let settingsModel = SettingsModel()

        Settings.noteFontName = "Menlo-Regular"
        Settings.noteFontSize = 16.0
        Settings.markdownStyling = false
        check(NoteAppearance.shared.fontName == "Menlo-Regular",
              "NoteAppearance must publish updated fontName")
        check(abs(NoteAppearance.shared.fontSize - 16.0) < 0.01,
              "NoteAppearance must publish updated fontSize")
        check(NoteAppearance.shared.markdownStyling == false,
              "NoteAppearance must publish updated markdownStyling")

        deck.syncPreferences()
        check(deck.fontName == "Menlo-Regular",
              "DeckModel.syncPreferences must sync fontName")

        settingsModel.syncFromDefaults()
        check(settingsModel.fontName == "Menlo-Regular",
              "SettingsModel.syncFromDefaults must sync fontName")
        check(abs(settingsModel.fontSize - 16.0) < 0.01,
              "SettingsModel.syncFromDefaults must sync fontSize")
    }

    private static func makeTextView(_ source: String) -> NSTextView {
        let storage = NSTextStorage(string: source)
        let layout = NSLayoutManager()
        let container = NSTextContainer(
            size: NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        return NSTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 500),
                          textContainer: container)
    }

    private static func makeTaskTextView(_ source: String) -> TaskTextView {
        let storage = NSTextStorage(string: source)
        let layout = HidingLayoutManager()
        let container = NSTextContainer(
            size: NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        return TaskTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 500),
                            textContainer: container)
    }

    @discardableResult
    private static func apply(to tv: NSTextView, ranges: [NSRange],
                              revealing active: NSRange?, markdown: Bool) -> [NSRange] {
        EditorStyleEngine.apply(to: tv,
                                ranges: ranges,
                                revealing: active,
                                ink: .textColor,
                                size: 13.5,
                                markdownEnabled: markdown,
                                bodyFont: { NSFont.systemFont(ofSize: $0) },
                                isCompletedTask: { $0.first == "☑" })
    }
}
