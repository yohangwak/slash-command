import Foundation
@testable import SlashCommandCore

/// Something that happens to the terminal between two of the app's calls.
enum SimEvent: Equatable, CustomStringConvertible {
    case permissionAppears, exitsToShell, suspended, editorTakesOver, workStarts, readFails, writeThrows
    case userTypes(String)
    case screenGoesBlank

    /// Event names (and the text a test chose to type): it ends up in test failure messages, so it never carries screen text.
    var description: String {
        switch self {
        case .permissionAppears: return "permissionAppears"
        case .exitsToShell: return "exitsToShell"
        case .suspended: return "suspended"
        case .editorTakesOver: return "editorTakesOver"
        case .workStarts: return "workStarts"
        case .readFails: return "readFails"
        case .writeThrows: return "writeThrows"
        case .userTypes(let text): return "userTypes(\"\(text)\")"
        case .screenGoesBlank: return "screenGoesBlank"
        }
    }
}

/// One line of what the app did to the terminal and what the terminal really was at that moment.
enum SimIO: Equatable {
    case read(ok: Bool, truth: SimTruth)
    /// Bytes the app wrote, and the truth at the moment of delivery.
    case write(String, truth: SimTruth)
    case writeFailed(String)
    case event(SimEvent)
    case user(String)
}

/// A terminal that wraps a fake agent. Every IO call is numbered from 0; the event scheduled at number `n` happens just before IO number `n`.
/// An overlay (a permission dialog, a shell, an editor, a blank screen) replaces what reads return and swallows writes.
final class SimTerminal: TerminalIO {
    let base: TerminalIO & SimAgent
    var schedule: [Int: SimEvent]
    private(set) var trace: [SimIO] = []
    /// The number the next IO call gets, so after a run it is the count of IO calls made.
    private(set) var seq = 0
    /// What `workStarts` did: true when the fake has a busy knob, false when the event was a no-op.
    private(set) var workStartApplied: Bool?

    private var overlay: (truth: SimTruth, lines: [String])?
    private var failNextRead = false
    private var writesThrow = false
    static let moved = "sim: target moved"
    static let permissionDialog = ["╭────────────────", "│ Bash command ⟦sim⟧", "│ Do you want to proceed?", "│ ❯ 1. Yes",
                                   "│   2. No, and tell Claude what to do differently (esc)", "╰────────────────"]

    init(base: TerminalIO & SimAgent, schedule: [Int: SimEvent] = [:]) {
        self.base = base
        self.schedule = schedule
    }

    var lastFailure: String? { writesThrow ? SimTerminal.moved : base.lastFailure }
    var screenLagMs: Int { base.screenLagMs }

    private var currentTruth: SimTruth { overlay?.truth ?? base.truth }
    /// Whether the agent process is still the terminal's foreground job (false once suspended or exited to shell).
    var agentInFront: Bool { currentTruth != .shell }

    private func begin() {
        if let event = schedule[seq] { apply(event) }
        seq += 1
    }

    private func apply(_ event: SimEvent) {
        trace.append(.event(event))
        switch event {
        case .permissionAppears: overlay = (.permission, SimTerminal.permissionDialog)
        case .exitsToShell: overlay = (.shell, ["me@mac proj % ⟦sim⟧"])
        case .suspended: overlay = (.shell, base.render() + ["", "zsh: suspended  claude ⟦sim⟧", "me@mac proj % "])
        case .editorTakesOver: overlay = (.editor, ["~", "~", "\"notes.txt\" ⟦sim⟧ 3L, 42B"])
        case .screenGoesBlank: overlay = (.foreign, [])
        case .workStarts: workStartApplied = base.simStartWork()
        case .readFails: failNextRead = true
        case .writeThrows: writesThrow = true
        case .userTypes(let text):
            trace.append(.user(text))
            base.handle(text)
        }
    }

    // MARK: reads

    /// True when this read goes through; false when the one-shot failure takes it.
    private func admitRead() -> Bool {
        if failNextRead {
            failNextRead = false
            trace.append(.read(ok: false, truth: currentTruth))
            return false
        }
        trace.append(.read(ok: true, truth: currentTruth))
        return true
    }

    func screen() -> [String]? {
        begin()
        guard admitRead() else { return nil }
        return overlay?.lines ?? base.screen()
    }

    func snapshot() -> ScreenSnapshot? {
        begin()
        return readSnapshot { base.snapshot() }
    }

    func freshSnapshot() -> ScreenSnapshot? {
        begin()
        return readSnapshot { base.freshSnapshot() }
    }

    private func readSnapshot(_ fromBase: () -> ScreenSnapshot?) -> ScreenSnapshot? {
        guard admitRead() else { return nil }
        if let overlay { return ScreenSnapshot(lines: overlay.lines, draft: nil) }
        return fromBase()
    }

    func draft() -> String? {
        begin()
        guard admitRead() else { return nil }
        return overlay == nil ? base.draft() : nil
    }

    // MARK: writes

    /// Records a write and says whether it should reach the fake.
    private func admitWrite(_ bytes: String) throws -> Bool {
        if writesThrow {
            trace.append(.writeFailed(bytes))
            throw SlashCommandError(SimTerminal.moved)
        }
        trace.append(.write(bytes, truth: currentTruth))
        return overlay == nil
    }

    func type(_ text: String) throws {
        begin()
        if try admitWrite(text) { try base.type(text) }
    }

    func press(_ key: Key) throws {
        begin()
        if try admitWrite(key.bytes) { try base.press(key) }
    }

    func press(_ key: Key, count: Int) throws {
        begin()
        guard count > 0 else { return }
        if try admitWrite(String(repeating: key.bytes, count: count)) { try base.press(key, count: count) }
    }
}
