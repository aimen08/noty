import AppKit
import Darwin

/// #58: notes.db holds notes but note.key, the key that encrypts them, is gone.
/// Nothing can be read or saved, and Noty used to show one alert and then sit
/// there with an empty deck that ignored every click. There are now two ways
/// out, and neither deletes anything:
/// - put the original key back, checked against the notes before it is used;
/// - move the locked notes aside into a dated folder and start an empty deck.
enum KeyRecovery {
    /// Everything that belongs to the locked notes and has to travel with them.
    /// The images do because the fresh deck references none of them, and launch
    /// clears unreferenced images. The sync index does because it describes the
    /// notes being moved: left behind, the next pass would take every one of
    /// them as deleted here and remove it from iCloud Drive. Without the index,
    /// synced notes come back from iCloud Drive instead.
    static let lockedItems = ["notes.db", "notes.db-wal", "notes.db-shm", "Images", "cloud-index.json"]

    private static var isPresenting = false

    static func present() {
        guard !isPresenting else { return }
        isPresenting = true
        defer { isPresenting = false }

        let alert = NSAlert()
        alert.messageText = L10n.text("storage.key_missing_title")
        alert.informativeText = L10n.text("storage.key_missing_body")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.text("storage.key_locate"))
        alert.addButton(withTitle: L10n.text("storage.key_start_over"))
        alert.addButton(withTitle: L10n.text("menu.quit"))
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn: locate()
        case .alertSecondButtonReturn: startOver()
        default: NSApp.terminate(nil)
        }
    }

    // MARK: Choices

    private static func locate() {
        let panel = NSOpenPanel()
        panel.message = L10n.text("storage.key_locate_message")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return again() }
        do {
            try verify(key: url)
            try install(key: url)
            relaunch()
        } catch {
            NSLog("Noty: chosen key rejected — \(error.localizedDescription)")
            let alert = NSAlert()
            alert.messageText = L10n.text("storage.key_wrong_title")
            alert.informativeText = L10n.text("storage.key_wrong_body")
            alert.alertStyle = .warning
            alert.runModal()
            again()
        }
    }

    private static func startOver() {
        let confirm = NSAlert()
        confirm.messageText = L10n.text("storage.key_start_over_title")
        confirm.informativeText = L10n.text("storage.key_start_over_body")
        confirm.alertStyle = .warning
        confirm.addButton(withTitle: L10n.text("storage.key_start_over"))
        confirm.addButton(withTitle: L10n.text("storage.cancel"))
        guard confirm.runModal() == .alertFirstButtonReturn else { return again() }
        do {
            let folder = try setAside()
            NSLog("Noty: locked notes moved to \(folder.path)")
            relaunch()
        } catch {
            NSLog("Noty: could not set the locked notes aside — \(error.localizedDescription)")
            let alert = NSAlert()
            alert.messageText = L10n.text("storage.error_title")
            alert.informativeText = error.localizedDescription
            alert.runModal()
            again()
        }
    }

    /// Back to the three choices, after the current modal session has ended.
    private static func again() {
        DispatchQueue.main.async { present() }
    }

    // MARK: Steps

    /// Throws unless `candidate` is a key that opens every note in `db`.
    static func verify(key candidate: URL, db: URL = Paths.db) throws {
        let data = try Data(contentsOf: candidate)
        guard data.count == 32 else { throw PersistenceError.invalidKey }
        _ = try Store(dbURL: db, keyURL: candidate).load()
    }

    /// Copies a verified key into place. Like key creation, it never replaces
    /// a key that is already there and never exposes a half-written one.
    static func install(key candidate: URL, at destination: URL = Paths.key) throws {
        let data = try Data(contentsOf: candidate)
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".note-key-\(UUID().uuidString)")
        let fd = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { Darwin.close(fd); Darwin.unlink(temporary.path) }
        let count = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard count == data.count, fsync(fd) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno == 0 ? EIO : errno))
        }
        guard Darwin.link(temporary.path, destination.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    /// Moves the locked notes into "Locked notes <date>" inside `support` and
    /// returns that folder. If any move fails, what already moved goes back, so
    /// the notes never end up split between two places.
    @discardableResult
    static func setAside(in support: URL = Paths.support, date: Date = Date()) throws -> URL {
        let fm = FileManager.default
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let folder = support.appendingPathComponent("Locked notes \(stamp.string(from: date))",
                                                    isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        var moved: [String] = []
        do {
            for name in lockedItems {
                let source = support.appendingPathComponent(name)
                guard fm.fileExists(atPath: source.path) else { continue }
                try fm.moveItem(at: source, to: folder.appendingPathComponent(name))
                moved.append(name)
            }
        } catch {
            for name in moved.reversed() {
                try? fm.moveItem(at: folder.appendingPathComponent(name),
                                 to: support.appendingPathComponent(name))
            }
            Darwin.rmdir(folder.path)   // only ever removes it if it is empty
            throw error
        }
        let readme = L10n.text("storage.locked_readme")
        try? readme.write(to: folder.appendingPathComponent("README.txt"),
                          atomically: true, encoding: .utf8)
        return folder
    }

    /// A fresh process picks up the restored key or the empty deck; this one
    /// already decided its store is unusable.
    private static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = true
        // A development instance must come back on its own data, not the user's.
        if let dir = Paths.isolatedDataDir { configuration.environment = ["NOTY_DATA_DIR": dir] }
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL,
                                           configuration: configuration) { _, error in
            DispatchQueue.main.async {
                if let error {
                    NSLog("Noty: relaunch after key recovery failed — \(error.localizedDescription)")
                }
                // Either way this process is done: on failure the user opens
                // Noty again by hand and lands on the recovered state.
                NSApp.terminate(nil)
            }
        }
    }
}
