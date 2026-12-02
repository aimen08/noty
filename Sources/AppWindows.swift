import AppKit

enum AppWindows {
    /// Settings, the Library and the note wall are workspaces: while one is up,
    /// Noty takes a Dock icon so it can be found with Cmd-Tab. A floating note
    /// is paper, not a workspace — it takes the icon only in native full
    /// screen, which needs it to own a Space. The borderless deck never does.
    static func didClose(_ notification: Notification) {
        refresh(closing: notification.object as? NSWindow)
    }

    static func refresh(closing: NSWindow? = nil) {
        DispatchQueue.main.async {
            let hasWorkspace = NSApp.windows.contains {
                $0 !== closing && ($0.isVisible || $0.isMiniaturized) && needsDock($0)
            }
            NSApp.setActivationPolicy(hasWorkspace ? .regular : .accessory)
        }
    }

    private static func needsDock(_ window: NSWindow) -> Bool {
        guard window.styleMask.contains(.titled) else { return false }
        if window is FloatingPanel { return window.styleMask.contains(.fullScreen) }
        // The search panel is titled too, but it is a panel, not a workspace.
        return window.canBecomeMain
    }
}
