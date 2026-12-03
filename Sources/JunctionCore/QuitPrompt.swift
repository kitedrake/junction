import Foundation

/// What Junction asks before quitting. Routing runs inside Junction, so quitting silences the virtual devices and
/// outputs until Junction opens again (the devices themselves stay: they live in the driver). Closing the window keeps
/// routing going from the menu bar, so that's the choice offered first.
public struct QuitPrompt: Equatable, Sendable {
    public enum Choice: Equatable, Sendable {
        /// Close Junction's windows and keep routing from the menu bar.
        case closeWindow
        case quit
        case cancel
    }

    /// The situation when the user asks Junction to quit.
    public struct Situation: Equatable, Sendable {
        /// Settings › Ask before quitting (on unless the user turned it off or ticked "Don't ask again").
        public var asks: Bool
        /// Outputs and virtual devices that are playing; with none, quitting silences nothing.
        public var runningSinks: Int
        /// Routing runs in Junction Helper with Keep routing after quitting Junction on: quitting stops nothing.
        public var routingOutlivesJunction: Bool
        /// macOS is logging out, restarting or shutting down.
        public var quitByMacOS: Bool
        /// Junction quits by itself: an update relaunching it, uninstalling, snapshot mode.
        public var quitByJunction: Bool
        /// Junction's main window is open (shown or in the Dock).
        public var windowOpen: Bool

        public init(asks: Bool = true, runningSinks: Int, routingOutlivesJunction: Bool = false, quitByMacOS: Bool = false,
                    quitByJunction: Bool = false, windowOpen: Bool) {
            self.asks = asks
            self.runningSinks = runningSinks
            self.routingOutlivesJunction = routingOutlivesJunction
            self.quitByMacOS = quitByMacOS
            self.quitByJunction = quitByJunction
            self.windowOpen = windowOpen
        }
    }

    public let message: String
    public let detail: String
    /// In button order: the first is the default (Return), Cancel answers Escape.
    public let choices: [Choice]

    /// Nil when Junction should quit without asking.
    public static func make(_ situation: Situation) -> QuitPrompt? {
        guard situation.asks, situation.runningSinks > 0, !situation.routingOutlivesJunction, !situation.quitByMacOS,
              !situation.quitByJunction else { return nil }
        let stops = "Sound stops on your virtual devices and outputs until you open Junction again. The devices stay."
        if situation.windowOpen {
            return QuitPrompt(message: "Quit Junction?",
                              detail: "\(stops) To keep the sound going, close the window instead: Junction keeps routing from the menu bar.",
                              choices: [.closeWindow, .quit, .cancel])
        }
        return QuitPrompt(message: "Quit Junction?",
                          detail: "\(stops) To keep the sound going, leave Junction running in the menu bar.",
                          choices: [.quit, .cancel])
    }

    public static func title(_ choice: Choice) -> String {
        switch choice {
        case .closeWindow: "Close Window"
        case .quit: "Quit"
        case .cancel: "Cancel"
        }
    }
}
