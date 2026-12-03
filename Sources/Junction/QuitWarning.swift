import AppKit
import JunctionCore

/// ⌘Q (or Quit in the Dock or the menu bar) asks first while something is routing, because quitting silences the
/// devices until Junction opens again; it offers to close the window instead. Settings › Ask before quitting turns it
/// off, as does "Don't ask again". Never asked when macOS logs out, restarts or shuts down, or when Junction quits by
/// itself (an update relaunching it, uninstalling, snapshot mode).
@MainActor
enum QuitWarning {
    static let key = "asksBeforeQuitting"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// Set just before Junction quits by itself, so the quit isn't questioned.
    static var quitsByItself = false

    static func quitWithoutAsking() {
        quitsByItself = true
        NSApp.terminate(nil)
    }

    /// The answer to `applicationShouldTerminate`.
    static func reply(model: AppModel) -> NSApplication.TerminateReply {
        let situation = QuitPrompt.Situation(
            asks: isOn,
            runningSinks: model.runningSinkCount,
            routingOutlivesJunction: model.placement.usesHelper && model.keepRoutingAfterQuit,
            quitByMacOS: macOSIsQuitting,
            quitByJunction: quitsByItself || model.isDemo,
            windowOpen: !mainWindows.isEmpty)
        guard let prompt = QuitPrompt.make(situation) else { return .terminateNow }

        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = prompt.message
        alert.informativeText = prompt.detail
        for choice in prompt.choices {
            let button = alert.addButton(withTitle: QuitPrompt.title(choice))
            if choice == .quit, prompt.choices.first != .quit {
                // ⌘Q again quits, so someone who meant it doesn't need the mouse.
                button.keyEquivalent = "q"
                button.keyEquivalentModifierMask = .command
            }
        }
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't ask again"
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        let choice = prompt.choices.indices.contains(index) ? prompt.choices[index] : .cancel
        if choice != .cancel, alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(false, forKey: key)
        }
        switch choice {
        case .quit:
            return .terminateNow
        case .closeWindow:
            for window in mainWindows { window.close() }
            return .terminateCancel
        case .cancel:
            return .terminateCancel
        }
    }

    private static var mainWindows: [NSWindow] {
        NSApp.windows.filter { ($0.identifier?.rawValue.hasPrefix("main") ?? false) && ($0.isVisible || $0.isMiniaturized) }
    }

    /// A quit Apple event that carries a reason comes from macOS logging out, restarting or shutting down; Quit in the
    /// Dock sends none.
    private static var macOSIsQuitting: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == AEEventClass(kCoreEventClass), event.eventID == AEEventID(kAEQuitApplication)
        else { return false }
        return event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
    }
}
