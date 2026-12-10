import Foundation
@testable import SlashCommandCore

/// What is really on the fake terminal, as opposed to what the app reads from it.
enum SimTruth: Equatable { case input, working, ourPicker, confirm, permission, shell, editor, foreign }

/// A fake agent that the sweep can wrap in a `SimTerminal`.
protocol SimAgent: AnyObject {
    /// Delivers bytes to the fake as if they were typed into the terminal.
    func handle(_ bytes: String)
    /// The screen as the fake draws it right now (an unreadable screen is `[]`).
    func render() -> [String]
    var truth: SimTruth { get }
    /// The text in the fake's input box, when the fake keeps one.
    var simDraft: String? { get }
    /// Starts a task in the fake (its busy knob). Returns false when the fake has no such knob.
    func simStartWork() -> Bool
}

extension SimAgent {
    var simDraft: String? { nil }
    func simStartWork() -> Bool { false }
}
