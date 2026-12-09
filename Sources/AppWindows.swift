import AppKit

enum AppWindows {
    /// Settings, the Library and the note wall are workspaces: while one is up,
    /// Noty takes a Dock icon so it can be found with Cmd-Tab — unless the
    /// Show Dock icon setting is off (#53). A floating note is paper, not a
    /// workspace — it takes the icon only in native full screen, which needs it
    /// to own a Space, setting or not. The borderless deck never does.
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
        needsDock(titled: window.styleMask.contains(.titled),
                  floatingNote: window is FloatingPanel,
                  fullScreen: window.styleMask.contains(.fullScreen),
                  canBecomeMain: window.canBecomeMain,
                  showDockIcon: Settings.showDockIcon)
    }

    static func needsDock(titled: Bool, floatingNote: Bool, fullScreen: Bool,
                          canBecomeMain: Bool, showDockIcon: Bool) -> Bool {
        guard titled else { return false }
        if floatingNote { return fullScreen }
        // The search panel is titled too, but it is a panel, not a workspace.
        return showDockIcon && canBecomeMain
    }
}
