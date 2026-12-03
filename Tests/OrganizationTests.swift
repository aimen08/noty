import AppKit
import Foundation
import SQLite3
import SwiftUI

enum OrganizationTests {
    static func run(check: (Bool, String) -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("noty-organize-\(UUID())")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let db = Store(dbURL: dir.appendingPathComponent("notes.db"), keyURL: dir.appendingPathComponent("key"))
            let store = NoteStore(store: db, seedWelcome: false, onError: { _ in })
            let first = store.create(body: "Release planning\n☐ Review", title: "Roadmap")
            let second = store.create(body: "Design notes")
            let ids: Set<String> = [first.id, second.id]
            check(store.organize(ids: ids, project: "  Noty  ", tags: ["设计", "Review", "review", " "]),
                  "batch organization must save")
            let loaded = try db.load()
            check(loaded.count == 2 && loaded.allSatisfy { $0.project == "Noty" && $0.tags == ["设计", "Review"] },
                  "project and deduplicated tags must survive database reopen")
            store.organize(ids: [first.id], tags: ["优先"], addingTags: true)
            check(store.note(id: first.id)?.tags == ["设计", "Review", "优先"], "batch add must retain prior tags")
            store.organize(ids: [first.id], archived: true)
            check(NoteQuery(text: "Roadmap 优先").results(in: store.notes).map(\.id) == [first.id],
                  "default search must span archived notes and AND words across content and tags")
            check(NoteQuery(scope: .active).results(in: store.notes).map(\.id) == [second.id], "active must exclude archive")
            check(NoteQuery(project: "Noty", tag: "review").results(in: store.notes).count == 2,
                  "project and case-insensitive tag filters must combine")
            check(NoteQuery(project: "Elsewhere").results(in: store.notes).isEmpty, "filters must not leak other projects")

            // Invalid writes must roll back the entire batch, not leave the first
            // note saved with a new project while a later row fails validation.
            var a = store.note(id: first.id)!, b = store.note(id: second.id)!
            a.project = "Should roll back"; b.color = Int.max
            do { try db.transaction(upserting: [a, b]); check(false, "invalid batch must fail") }
            catch { /* expected */ }
            check(try db.load().allSatisfy { $0.project == "Noty" }, "transaction must roll back earlier rows")

            check(store.trash(ids: ids), "batch trash must save")
            check(store.active.isEmpty && store.archived.isEmpty && store.trash.count == 2,
                  "trash must be separate from active and archive")
            let reopened = NoteStore(store: db, seedWelcome: false, onError: { _ in })
            check(reopened.trash.count == 2, "trash must survive relaunch")
            check(NoteQuery().results(in: reopened.notes).isEmpty, "all search must exclude trash")
            check(NoteQuery(scope: .trash, text: "Roadmap").results(in: reopened.notes).count == 1,
                  "trash must be searchable")
            store.undoDelete()
            check(store.trash.isEmpty && store.archived.count == 1 && store.active.count == 1,
                  "batch undo must restore all notes with their former archive state")
            let merged = store.merge(ids: ids)
            check(merged?.body.contains("Release planning") == true && merged?.body.contains("Design notes") == true,
                  "merge must preserve both bodies")
            check(merged?.project == "Noty" && merged?.tags.contains("优先") == true && store.trash.count == 2,
                  "merge must combine organization and retain originals in trash")
            check(store.permanentlyDelete(ids: ids) && store.notes.count == 1, "purge must only remove selected trash")
            check(store.permanentlyDelete(ids: [merged!.id]) && store.notes.count == 1,
                  "permanent delete must never remove a living note")

            try importAndFormats(dir, check)
            trashSync(check)
            try syncWithTrash(dir, check)
            readOnlyEditor(check)
            floatingWindows(check)
        } catch { check(false, "Organization regression: \(error)") }
    }

    private static func importAndFormats(_ dir: URL, _ check: (Bool, String) -> Void) throws {
        let db = Store(dbURL: dir.appendingPathComponent("import.db"), keyURL: dir.appendingPathComponent("import.key"))
        let store = NoteStore(store: db, seedWelcome: false, onError: { _ in })
        var original = Note(title: "Release", body: "Keep both versions", project: "项目: One", tags: ["设计", "quoted \"tag\""])
        check(store.importNotes([original, original]).added == 1, "one import must skip exact duplicates inside the batch")
        let repeatImport = store.importNotes([original])
        check(repeatImport.added == 0 && repeatImport.skipped == 1 && repeatImport.failed == 0,
                  "repeat import must skip without reporting an error")
        original.body = "An older or newer different version"
        check(store.importNotes([original]).added == 1 && Set(store.notes.map(\.id)).count == 2,
                  "same identity with different content must be retained separately")
        var other = original; other.id = UUID().uuidString; other.project = "Another project"
        check(store.importNotes([other]).added == 1, "dedup must not discard identical notes from distinct projects")

        original.deletedAt = Date(timeIntervalSince1970: 1000)
        let document = NoteDocument.parse(NoteDocument.render(original), fallbackTitle: "").note
        check(document.project == original.project && document.tags == original.tags && document.deletedAt == original.deletedAt,
                  "Markdown metadata must round-trip Unicode, quotes, colons and deletion time")
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let archive = try Transfer.decodeArchive(enc.encode(StickyArchive(notes: [StickyNote(original)])))[0]
        check(archive.project == original.project && archive.tags == original.tags && archive.isTrashed,
                  "archive must preserve new organization and trash metadata")
        var legacy = try JSONSerialization.jsonObject(with: enc.encode(StickyArchive(notes: [StickyNote(original)]))) as! [String: Any]
        var rows = legacy["notes"] as! [[String: Any]]
        for field in ["project", "tags", "deletedAt"] { rows[0].removeValue(forKey: field) }
        legacy["notes"] = rows; legacy["version"] = 3
        let old = try Transfer.decodeArchive(JSONSerialization.data(withJSONObject: legacy))[0]
        check(old.project.isEmpty && old.tags.isEmpty && !old.isTrashed, "version 3 archives must use safe defaults")

        let image = NSImage(size: NSSize(width: 10, height: 10))
        image.lockFocus(); NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 10, height: 10).fill(); image.unlockFocus()
        let imageID = ImageStore.save(image: image)!
        let secondID = ImageStore.save(data: ImageStore.data(id: imageID)!, ext: "png")!
        defer { ImageStore.delete(ids: [imageID, secondID]) }
        let picture = Note(body: ImageStore.token(id: imageID, width: 200))
        let copy = Note(body: ImageStore.token(id: secondID, width: 200))
        let result = store.importNotes([picture, copy])
        check(result.added == 1 && result.skipped == 1, "same picture under remapped IDs must deduplicate")
        store.delete(id: picture.id)
        check(ImageStore.data(id: imageID) != nil, "moving a picture to trash must retain image data")
        check(store.restore(ids: [picture.id]), "trashed picture must restore")

        // Emptying Trash removes only what the purged notes owned.
        let unrelated = ImageStore.save(data: ImageStore.data(id: imageID)!, ext: "png")!
        defer { ImageStore.delete(ids: [unrelated]) }
        store.delete(id: picture.id)
        check(store.permanentlyDelete(ids: [picture.id]), "trashed picture must purge")
        check(ImageStore.data(id: imageID) == nil, "purging must remove the note's own image")
        check(ImageStore.data(id: unrelated) != nil,
              "purging must not sweep images no note references yet (a cut waiting to be pasted)")

        // Legacy documents say nothing about project and tags.
        var organized = Note(title: "Plan", body: "Body", project: "Noty", tags: ["a"])
        let full = NoteDocument.render(organized)
        check(NoteDocument.parse(full, fallbackTitle: "").declaresOrganization, "new documents must declare organization")
        let legacyDoc = full.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("project:") && !$0.hasPrefix("tags:") }.joined(separator: "\n")
        check(!NoteDocument.parse(legacyDoc, fallbackTitle: "").declaresOrganization,
              "a document from an older version must not declare organization")
        organized.project = ""; organized.tags = []
        check(NoteDocument.parse(NoteDocument.render(organized), fallbackTitle: "").declaresOrganization,
              "cleared project and tags must still be written, so a clear is not mistaken for an old document")

        // A note that was already in Trash when the backup was taken must not
        // arrive as a tombstone for a live note elsewhere.
        let tombstone = Note(id: "backup-tomb", body: "Deleted before the backup", deletedAt: Date())
        check(store.importNotes([tombstone]).added == 1, "a trashed note in a backup must import")
        check(store.notes.contains { $0.body == tombstone.body && $0.isTrashed && $0.id != tombstone.id },
              "an imported trashed note must take a new identity")

        // Trash empties itself after the retention period, and only then.
        let aged = Note(body: "Trashed long ago", deletedAt: Date().addingTimeInterval(-NoteStore.trashRetention - 3600))
        let recent = Note(body: "Trashed yesterday", deletedAt: Date().addingTimeInterval(-86_400))
        let alive = Note(body: "Still here")
        try db.transaction(upserting: [aged, recent, alive])
        let relaunched = NoteStore(store: db, seedWelcome: false, onError: { _ in })
        check(relaunched.note(id: aged.id) == nil, "trash older than the retention period must be purged at launch")
        check(relaunched.note(id: recent.id)?.isTrashed == true && relaunched.note(id: alive.id) != nil,
              "recent trash and living notes must survive the launch purge")
    }

    private static func trashSync(_ check: (Bool, String) -> Void) {
        let trashed = Note(id: "trash", body: "Original", deletedAt: Date())
        let remote = SyncPlan.RemoteFile(fileName: "Trash.md", noteID: trashed.id,
                                        declaredModified: .distantPast, fileModified: .distantPast)
        let index = CloudSyncIndex()
        check(SyncPlan.actions(notes: [trashed], remote: [], unresolved: [], index: index).isEmpty,
                  "trash must not be pushed as a new note after losing its sync index")
        check(SyncPlan.actions(notes: [trashed], remote: [remote], unresolved: [], index: index)
              == [.deleteRemote(fileName: "Trash.md")], "persistent tombstone must delete remote instead of resurrecting locally")
        var restored = trashed; restored.deletedAt = nil
        check(SyncPlan.actions(notes: [restored], remote: [], unresolved: [], index: index)
              == [.push(noteID: restored.id, existingFileName: nil)], "restoring trash must make a note syncable again")

        // Restored on another Mac after it was trashed here: the newer document
        // wins, or two Macs re-trash each other's restore forever.
        let trashedAt = Date(timeIntervalSince1970: 2_000)
        let tomb = Note(id: "bounce", body: "Original", deletedAt: trashedAt)
        let later = trashedAt.addingTimeInterval(60)
        let restoredElsewhere = SyncPlan.RemoteFile(fileName: "Bounce.md", noteID: tomb.id,
                                                    declaredModified: later, fileModified: later)
        check(SyncPlan.actions(notes: [tomb], remote: [restoredElsewhere], unresolved: [], index: CloudSyncIndex())
              == [.pull(fileName: "Bounce.md")], "a document newer than the trash must be pulled, restoring the note")
        var synced = CloudSyncIndex()
        synced.record(noteID: tomb.id, fileName: "Bounce.md", noteModified: later, fileModified: later)
        check(SyncPlan.actions(notes: [tomb], remote: [restoredElsewhere], unresolved: [], index: synced)
              == [.deleteRemote(fileName: "Bounce.md")], "a document unchanged since the last sync must still be deleted")
        let stale = SyncPlan.RemoteFile(fileName: "Bounce.md", noteID: tomb.id,
                                        declaredModified: trashedAt.addingTimeInterval(-60),
                                        fileModified: trashedAt.addingTimeInterval(-60))
        check(SyncPlan.actions(notes: [tomb], remote: [stale], unresolved: [], index: CloudSyncIndex())
              == [.deleteRemote(fileName: "Bounce.md")], "a document older than the trash must be deleted")
        check(SyncPlan.actions(notes: [tomb], remote: [], unresolved: [], index: synced)
              == [.forget(noteID: tomb.id)], "trash with no document left must drop its index entry")
        var back = tomb; back.deletedAt = nil
        var forgotten = synced; forgotten.forget(noteID: tomb.id)
        check(SyncPlan.actions(notes: [back], remote: [], unresolved: [], index: forgotten)
              == [.push(noteID: tomb.id, existingFileName: nil)], "after forgetting, a restore must push, not re-trash")
    }

    private static func floatingWindows(_ check: (Bool, String) -> Void) {
        _ = NSApplication.shared
        let store = NoteStore.shared
        let a = store.create(body: "Floating A"), b = store.create(body: "Floating B")
        let windows = FloatingNotes()
        windows.open(ids: [a.id, b.id])
        check(windows.noteIDs == [a.id, b.id], "opening a second note must leave both floating")
        windows.open(ids: [a.id])
        check(windows.noteIDs.count == 2, "reopening a note must focus, not duplicate its window")
        if let first = NSApp.windows.first(where: { $0.title == a.displayTitle }),
           let second = NSApp.windows.first(where: { $0.title == b.displayTitle }),
           let screen = first.screen {
            let original = first.frame, other = second.frame
            let defaultSize = Settings.floatingNoteSize
            check(first.styleMask.contains(.titled) && first.styleMask.contains(.resizable),
                  "each note must support native full screen")
            check(first.collectionBehavior.contains(.fullScreenAuxiliary),
                  "outside full screen a note must still sit over other apps' full-screen Spaces")
            check(first.titlebarAppearsTransparent && first.titleVisibility == .hidden
                  && first.standardWindowButton(.closeButton)?.isHidden == true,
                  "a floating note must read as paper, not a titled window")
            windows.maximize(id: a.id)
            check(first.frame == screen.visibleFrame && second.frame == other,
                  "maximizing one note must fill the usable screen without moving another")
            check(Settings.floatingNoteSize == defaultSize,
                  "maximizing must not overwrite the preferred size of new notes")
            windows.maximize(id: a.id)
            check(first.frame == screen.visibleFrame && windows.noteIDs.count == 2,
                  "asking to maximize a maximized note must leave it maximized, not restore it")
            first.zoom(nil)
            check(first.frame == original && windows.noteIDs.count == 2,
                  "the window's own zoom must restore the same note's original frame without duplication")
            first.performClose(nil)
            check(windows.noteIDs == [b.id] && store.note(id: a.id)?.isTrashed == false,
                  "the native close button must release only its window, without deleting the note")
            windows.open(ids: [a.id])
        } else { check(false, "floating note windows must be discoverable for geometry checks") }
        store.updateBody(id: a.id, body: "Edited A")
        windows.close(id: a.id)
        check(windows.noteIDs == [b.id] && store.note(id: a.id)?.body == "Edited A",
                  "closing one floating note must save it and leave the other open")
        windows.closeAll()
        check(windows.noteIDs.isEmpty, "close all must release every note window")

        // Issue #21: a note reopens where it was left; idle tuck can be turned off.
        let titleA = store.note(id: a.id)?.displayTitle ?? ""
        windows.open(ids: [a.id])
        if let window = NSApp.windows.first(where: { $0.title == titleA && $0.isVisible }),
           let visible = window.screen?.visibleFrame {
            let spot = NSRect(x: visible.minX + 40, y: visible.minY + 50, width: 330, height: 260)
            window.setFrame(spot, display: false)
            windows.close(id: a.id)
            windows.open(ids: [a.id])
            let reopened = NSApp.windows.first(where: { $0.title == titleA && $0.isVisible })
            check(reopened?.frame == spot, "a floating note must reopen where it was last left")
            windows.maximize(id: a.id)
            windows.rememberAll()
            check(FloatingNotes.rememberedFrame(for: a.id) == spot,
                  "a maximized note must remember its own frame, not the whole screen")
            windows.closeAll()
            check(FloatingNotes.rememberedFrame(for: a.id) == spot,
                  "closing a maximized note must keep the frame it restores to")
        } else { check(false, "a reopened floating note must be discoverable") }
        FloatingNotes.remember(NSRect(x: -90_000, y: -90_000, width: 330, height: 260), for: b.id)
        check(FloatingNotes.rememberedFrame(for: b.id) == nil,
              "a spot on a display that is gone must fall back to the default placement")
        windows.open(ids: [b.id])
        check(NSApp.windows.contains { $0.title == b.displayTitle && $0.isVisible && $0.frame.minX > -50_000 },
              "a note last left off-screen must open on a connected screen")
        windows.closeAll()

        check(Settings.tuckIdleFloatingNotes && !Settings.openNotesFloating,
              "floating notes must keep today's behaviour by default")
        let beyond = Settings.noteIdleTimeout + 1
        check(FloatingNote.shouldTuck(idleFor: beyond, inUse: false), "an idle unused note must tuck by default")
        check(!FloatingNote.shouldTuck(idleFor: beyond, inUse: true), "a note in use must never tuck")
        check(!FloatingNote.shouldTuck(idleFor: 5, inUse: false), "a note must not tuck before the timeout")
        Settings.tuckIdleFloatingNotes = false
        check(!FloatingNote.shouldTuck(idleFor: beyond * 100, inUse: false),
              "with idle tuck off, floating notes must stay where they were put")
        Settings.tuckIdleFloatingNotes = true

        store.trash(ids: [a.id, b.id]); store.permanentlyDelete(ids: [a.id, b.id])
    }

    private static func readOnlyEditor(_ check: (Bool, String) -> Void) {
        var body = "☐ Preserve this task"
        let bridge = EditorBridge()
        var parent = NoteTextView(text: Binding(get: { body }, set: { body = $0 }),
                                  ink: .textColor, bridge: bridge, autofocus: false,
                                  editable: false)
        let coordinator = NoteTextView.Coordinator(parent)
        let storage = NSTextStorage(string: body)
        let layout = HidingLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 400, height: 600))
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        let textView = TaskTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400), textContainer: container)
        check(textView.string == body, "read-only fixture must contain the original task")
        textView.isEditable = false
        textView.delegate = coordinator
        coordinator.attach(to: textView)
        bridge.textView = textView
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        bridge.toggleTaskLine()
        check(textView.string == body, "a checkbox action must not modify a read-only trash preview")
        textView.insertImageTokens([ImageStore.token(id: UUID().uuidString, width: nil)])
        check(textView.string == body, "image insertion must not modify a read-only trash preview")
        parent.editable = true
        coordinator.parent = parent
        textView.isEditable = true
        bridge.toggleTaskLine()
        check(textView.string == "☑ Preserve this task", "restored notes must remain editable")
    }

    private static func syncWithTrash(_ dir: URL, _ check: (Bool, String) -> Void) throws {
        let db = Store(dbURL: dir.appendingPathComponent("sync.db"), keyURL: dir.appendingPathComponent("sync.key"))
        let store = NoteStore(store: db, seedWelcome: false, onError: { _ in })
        let folder = SyncRunnerTests.FakeFolder()
        let enabled = Settings.cloudSyncEnabled
        Settings.cloudSyncEnabled = true
        defer { Settings.cloudSyncEnabled = enabled }
        let sync = CloudSync(folder: folder, store: store, indexURL: dir.appendingPathComponent("index.json"))
        let note = store.create(body: "Original text")
        store.organize(ids: [note.id], project: "Shared project", tags: ["tag"])
        sync.syncNow()
        guard let name = folder.files.keys.first else { check(false, "initial sync must write a note"); return }
        let mirrored = NoteDocument.parse(folder.files[name]!, fallbackTitle: "").note
        check(mirrored.project == "Shared project" && mirrored.tags == ["tag"], "sync must carry organization metadata")
        // A phone edit made before a local move to Trash, arriving after it:
        // the trash is newer, so the document goes — the edit survives in Conflicts.
        var remote = mirrored; remote.body = "Remote edit that must not vanish"
        folder.files[name] = NoteDocument.render(remote)
        folder.dates[name] = Date().addingTimeInterval(-10)
        store.delete(id: note.id)
        sync.syncNow()
        check(folder.files.isEmpty && folder.conflicts.values.contains(where: { $0.contains(remote.body) }),
                  "deleting remotely must keep an earlier phone edit in Conflicts")
        sync.syncNow()
        check(folder.files.isEmpty && store.trash.count == 1, "next sync must not republish trash")
        store.restore(ids: [note.id])
        sync.syncNow()
        check(folder.files.count == 1 && store.active.count == 1, "restoring must republish the note")

        // Edited on the phone *after* the move to Trash: the newer intent wins
        // and the note comes back with the edit, organization intact.
        guard let current = folder.files.keys.first else { check(false, "restore must write a file"); return }
        store.delete(id: note.id)
        var later = NoteDocument.parse(folder.files[current]!, fallbackTitle: "").note
        later.body = "Edited on the phone after the trash"
        folder.files[current] = NoteDocument.render(later)
        folder.dates[current] = Date().addingTimeInterval(10)
        sync.syncNow()
        check(store.note(id: note.id).map { !$0.isTrashed && $0.body == later.body } == true
              && folder.files.count == 1,
              "a document edited after the trash must bring the note back")

        // A document last saved by Noty 1.9, which drops project and tags,
        // must not wipe them here.
        let legacy = folder.files[current]!.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("project:") && !$0.hasPrefix("tags:") }
            .joined(separator: "\n").replacingOccurrences(of: later.body, with: "Edited on 1.9")
        folder.files[current] = legacy
        folder.dates[current] = Date().addingTimeInterval(20)
        sync.syncNow()
        check(store.note(id: note.id).map { $0.body == "Edited on 1.9" && $0.project == "Shared project" && $0.tags == ["tag"] } == true,
              "pulling a document from an older version must keep project and tags")
        folder.files.removeAll(); folder.dates.removeAll()
        sync.syncNow()
        check(store.trash.count == 1, "a remote deletion must retain a local recoverable copy")
        sync.syncNow()
        check(folder.files.isEmpty, "remote deletion must stay deleted on repeated passes")
    }
}
