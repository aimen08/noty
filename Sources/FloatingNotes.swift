import AppKit

/// One controller per note. Opening or closing one never replaces another.
final class FloatingNotes {
    static let shared = FloatingNotes()
    private var windows: [String: FloatingNote] = [:]
    private var draggingID: String?
    var noteIDs: Set<String> { Set(windows.keys) }

    func contains(id: String) -> Bool { windows[id] != nil }
    func focus(id: String) { windows[id]?.focus() }
    func applyLevels() { windows.values.forEach { $0.applyLevel() } }

    /// Maximize, not toggle: asked from the deck or the Library, a note that
    /// is already maximized stays that way. Its own header button toggles.
    func maximize(id: String) {
        open(ids: [id])
        guard let window = windows[id] else { return }
        if window.windowState.maximized { window.focus() } else { window.toggleMaximize() }
    }

    func fullScreen(id: String) {
        open(ids: [id])
        windows[id]?.enterFullScreen()
    }

    func present(id: String, under point: NSPoint, grabOffset: NSPoint, frame: NSRect? = nil) {
        guard let note = NoteStore.shared.note(id: id), !note.isTrashed else { return }
        if let existing = windows[id] { existing.focus(); return }
        let controller = FloatingNote()
        controller.onClose = { [weak self] in self?.windows.removeValue(forKey: id) }
        windows[id] = controller
        draggingID = id
        controller.present(id: id, under: point, grabOffset: grabOffset, frame: frame)
    }

    func dragTo(_ point: NSPoint) {
        if let id = draggingID { windows[id]?.dragTo(point) }
    }

    func endDrag(cancelled: Bool) {
        if let id = draggingID { windows[id]?.endDrag(cancelled: cancelled) }
        draggingID = nil
    }

    func open(ids: [String]) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        // Cascade from the windows already up. Counting them inside the loop
        // (which adds one per note) stepped by two and stacked every fifth.
        let existing = windows.count
        for (index, id) in ids.enumerated() {
            if contains(id: id) { focus(id: id); continue }
            // Back where it was last left, when that spot is still on a screen.
            if let frame = Self.rememberedFrame(for: id) {
                present(id: id, under: frame.origin, grabOffset: .zero, frame: frame)
                endDrag(cancelled: false)
                continue
            }
            let offset = CGFloat((existing + index) % 8) * 28
            let size = Settings.floatingNoteSize
            let visible = screen.visibleFrame
            let point = NSPoint(x: max(visible.minX, min(visible.maxX - size.width, visible.midX - size.width / 2 + offset)),
                                y: max(visible.minY, min(visible.maxY - size.height, visible.midY - size.height / 2 - offset)))
            present(id: id, under: point, grabOffset: .zero)
            endDrag(cancelled: false)
        }
    }

    func close(id: String) { windows[id]?.tuck(animated: false) }
    func closeAll() { Array(windows.values).forEach { $0.tuck(animated: false) } }

    // MARK: Where each note was left

    /// Quitting closes nothing, so record every open note's spot on the way out.
    func rememberAll() {
        for (id, window) in windows { window.restingFrame.map { Self.remember($0, for: id) } }
    }

    static func remember(_ frame: NSRect, for id: String) {
        // Prune notes that no longer exist while we are here.
        let known = Set(NoteStore.shared.notes.map(\.id))
        var frames = Settings.floatingFrames.filter { known.contains($0.key) }
        frames[id] = NSStringFromRect(frame)
        Settings.floatingFrames = frames
    }

    /// The note's last spot, if enough of it is still on a connected screen
    /// to grab — a display may have been unplugged since.
    static func rememberedFrame(for id: String) -> NSRect? {
        guard let saved = Settings.floatingFrames[id] else { return nil }
        let frame = NSRectFromString(saved)
        guard frame.width >= 200, frame.height >= 150,
              NSScreen.screens.contains(where: {
                  let visible = $0.visibleFrame.intersection(frame)
                  return visible.width >= 80 && visible.height >= 60
              }) else { return nil }
        return frame
    }
}
