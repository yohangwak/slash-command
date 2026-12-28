import Foundation

// Switches the model and effort with the Antigravity CLI (`agy`; checked versions are in docs/agents.md).
//
// Measured 2026-10-07 (in a separately opened test terminal):
// - `/model` opens a "Switch Model" picker: `>` is the cursor, `(current)` marks the current model, below it an `Effort ◂ ●━●━◉ ▸` slider (left/right arrows) and
//   under that the step names (`low medium high`, different per model). Enter confirms; Esc closes it with "Exited /model command".
// - Once confirmed, `⎿  Model set to Gemini 3.7 Flash (Medium)` is left under `> /model`.
// - RED: confirming saves the "new session default" in the `model` key of `~/.gemini/antigravity-cli/settings.json` (there is no "this session only").
//   So after the switch only that key is restored to its pre-switch value.
// - While working, a spinner (`⣻  Generating...`) runs above the input line. The input line (`>`) still looks empty.

public enum AgyScreen {
    public struct Row: Equatable, Sendable {
        public let name: String
        public let current: Bool
        public let cursor: Bool
    }

    public struct Slider: Equatable, Sendable {
        public let labels: [String]
        public let selected: Int
    }

    static func trimmed(_ screen: [String]) -> [String] {
        var lines = screen.map { $0.trimmingCharacters(in: .whitespaces) }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    static func isRule(_ line: String) -> Bool { line.count >= 8 && line.allSatisfy { $0 == "─" } }

    static func isSpinner(_ line: String) -> Bool {
        line.unicodeScalars.first.map { (0x2800...0x28FF).contains($0.value) } ?? false
    }

    // MARK: Input line

    /// The bottom area: `────`, `> input`, `────`, the hint line (`? for shortcuts … <model> · <effort>`).
    /// Typing text that starts with `/` attaches a command list below (`> /model  Set a model…`, `↑/↓ Navigate · enter Select · tab Complete`) and
    /// the hint line changes to `esc to cancel`. While working the hint line is also `esc to cancel`, but there is no command list and a spinner (`⣽  Working...`) runs above
    /// (measured 2026-10-07). Either way the input line is read as it is.
    static func bottom(_ screen: [String]) -> (input: String, footer: String, popup: Bool, busy: Bool, state: String?)? {
        let lines = trimmed(screen).filter { !$0.isEmpty }
        // Input box = horizontal rule, `>` line, horizontal rule. Finds the last one within the bottom eight lines (the `>` line of the command list has no rule below it).
        guard let index = lines.indices.reversed().prefix(8).first(where: {
            lines[$0].hasPrefix(">") && $0 >= 1 && $0 + 1 < lines.count && isRule(lines[$0 - 1]) && isRule(lines[$0 + 1])
        }) else { return nil }
        let after = Array(lines[(index + 2)...])
        let popup = after.contains { $0.hasPrefix("↑/↓ Navigate") }
        let footer = popup ? "" : (after.last ?? "")
        var input = String(lines[index].dropFirst()).trimmingCharacters(in: .whitespaces)
        let above = index >= 2 ? lines[index - 2] : ""
        let state = status(after)
        if isModeNotice(input, tag: statusTag(after)) { input = "" }
        let busy = isSpinner(above) || above.contains("Working") || above.contains("Generating") || footer.hasPrefix("esc to cancel")
            || (state != nil && state != "READY")
        return (input, footer, popup, busy, state)
    }

    /// 1.5 replaced the hint line with a status block under the input box (measured 2026-12-03, 1.5.23):
    /// `╭─ ● READY [auto] ╱ Gemini 4 Neon (High) ╱ folder (branch)` · `╰─ ctx ··· 0.0% · 5h 5% …`. While working it reads `⚙ WORKING`,
    /// while starting `⏳ INITIALIZING`. Returns that state word, or nil when there is no status block (1.4 and earlier).
    /// In a wide window (150 columns, measured 2026-12-03) the block is one line: `● READY [auto] ╱ Gemini 4 Neon (High) ╱ folder  │  ctx ···`.
    static func status(_ after: [String]) -> String? {
        guard let line = after.last(where: { $0.hasPrefix("╭─") || isStatusLine($0) }) else { return nil }
        let words = (line.hasPrefix("╭─") ? line.dropFirst(2) : Substring(line)).split(separator: " ").map(String.init)
        // The first word is a glyph (`●`, `⚙`, `⏳`), the second the state.
        return words.first { $0.count > 1 && $0.uppercased() == $0 && $0.allSatisfy(\.isLetter) }
    }

    /// 1.5 shows the agent mode in an empty input line until something is typed. It is not a draft.
    /// Only the exact sentences 1.5.23 shows (measured 2026-12-03 by cycling with Shift+Tab; the default mode shows none),
    /// so a draft the user typed that merely looks like one is still a draft.
    static let modeNotices: Set<String> = [
        "Auto mode: edits & safe commands auto-approved (shift+tab to cycle)",
        "Plan mode: research & plan only (shift+tab to cycle)",
        "Accept-edits mode: file edits auto-approved (shift+tab to cycle)",
    ]

    /// The one-line status block: a glyph, an upper-case state word, then ` ╱ ` before the model.
    static func isStatusLine(_ line: String) -> Bool {
        let words = line.split(separator: " ")
        guard words.count > 3, words[0].count == 1, !(words[0].first?.isLetter ?? true), line.contains(" ╱ ") else { return false }
        return words[1].count > 1 && words[1].allSatisfy { $0.isUppercase }
    }

    static func isModeNotice(_ input: String) -> Bool {
        modeNotices.contains(input)
    }

    /// The notice counts only when it names the mode the status block shows (`[auto]` · `[plan]` · `[edits]`). A user who types exactly
    /// the notice of the mode in use cannot be told apart on screen (the notice differs only by colour); that one draft would be read as empty.
    static func isModeNotice(_ input: String, tag: String?) -> Bool {
        guard isModeNotice(input) else { return false }
        guard let tag else { return true }   // 1.4 and earlier have no status block
        let mode = ["auto": "Auto mode:", "plan": "Plan mode:", "edits": "Accept-edits mode:"][tag]
        return mode.map { input.hasPrefix($0) } ?? false
    }

    /// The bracketed mode of the status block (`● READY [auto] ╱ …` → `auto`), nil if there is none.
    static func statusTag(_ after: [String]) -> String? {
        guard let line = after.last(where: { $0.hasPrefix("╭─") || isStatusLine($0) }),
              let open = line.firstIndex(of: "["), let close = line[open...].firstIndex(of: "]") else { return nil }
        return String(line[line.index(after: open)..<close])
    }

    public static func idle(_ screen: [String]) -> Bool {
        guard let bottom = bottom(screen) else { return false }
        let ready = bottom.footer.hasPrefix("? for shortcuts") || bottom.state == "READY"
        return !bottom.busy && !bottom.popup && bottom.input.isEmpty && ready
    }

    public static func draft(_ screen: [String]) -> String? { bottom(screen)?.input }

    // MARK: Picker

    /// The picker is "open" when: the bottom line is the `Keyboard: …` hint and there is a `Switch Model` header above.
    /// The model rows are below the divider (`────`) and above the `Effort` line; the slider line and the name line under it are read by column position.
    public static func picker(_ screen: [String]) -> (rows: [Row], slider: Slider?)? {
        let lines = trimmed(screen)
        // The hint line (`Keyboard: …`) is at the bottom, followed only by the 1.4 one-line model footer or the 1.5 status block (which may wrap in narrow windows).
        guard let footerIndex = lines.lastIndex(where: { $0.hasPrefix("Keyboard:") && $0.contains("enter Select") }) else { return nil }
        let trailing = lines[(footerIndex + 1)...].filter { !$0.isEmpty }
        if !trailing.isEmpty {
            let statusHead: Bool = {
                if isStatusLine(trailing[0]) { return true }
                guard trailing[0].hasPrefix("╭─"), trailing.contains(where: { $0.hasPrefix("╰─") }) else { return false }
                return isStatusLine(String(trailing[0].dropFirst(2)).trimmingCharacters(in: .whitespaces))
            }()
            let validStatusBlock = trailing.count <= 6 && statusHead
            let legacyEfforts: Set<String> = ["minimal", "low", "medium", "high", "xhigh", "extrahigh", "max", "none"]
            let validLegacyFooter: Bool = {
                guard trailing.count == 1, let sep = trailing[0].range(of: " · ", options: .backwards) else { return false }
                let effortPart = key(String(trailing[0][sep.upperBound...]))
                return !trailing[0][..<sep.lowerBound].trimmingCharacters(in: .whitespaces).isEmpty && legacyEfforts.contains(effortPart)
            }()
            guard (validStatusBlock || validLegacyFooter),
                  !trailing.contains(where: { isRule($0) || $0.hasPrefix(">") }) else { return nil }
        }
        guard let header = lines[..<footerIndex].lastIndex(of: "Switch Model"),
              let rule = lines[(header + 1)..<footerIndex].firstIndex(where: { isRule($0) }) else { return nil }
        let effort = lines[(rule + 1)..<footerIndex].firstIndex { $0.hasPrefix("Effort") && $0.contains("◂") }
        // Orchestrator replaces the Effort slider with a `▸ Planner …` / `Executor …` sub-control block; stop reading model rows before it.
        let controls = effort ?? lines[(rule + 1)..<footerIndex].firstIndex { $0.hasPrefix("▸ ") }
        var rows: [Row] = []
        for line in lines[(rule + 1)..<(controls ?? footerIndex)] where !line.isEmpty {
            var text = line
            let cursor = text.hasPrefix(">")
            if cursor { text = String(text.dropFirst()) }
            text = text.trimmingCharacters(in: .whitespaces)
            var current = false
            if let range = text.range(of: "(current)") {
                current = true
                text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            if !text.isEmpty { rows.append(Row(name: text, current: current, cursor: cursor)) }
        }
        return (rows, effort.flatMap { _ in slider(screen) })
    }

    /// Whether the screen shows an `Effort ◂ … ▸` line. When it does but `picker(_:).slider` is nil, the slider could not be read — that is not a model without effort.
    public static func hasEffortLine(_ screen: [String]) -> Bool {
        trimmed(screen).contains { $0.hasPrefix("Effort") && $0.contains("◂") }
    }

    /// Aligns the dots of the slider line (`Effort ◂ ●━━●━━◉ ▸`) with the names in the line below it by visual column position. The selected step is `◉`.
    /// Tabs are expanded to 8-column stops because tmux can compress leading spaces on the label line into `\t` (measured on 80-column panes).
    static func slider(_ screen: [String]) -> Slider? {
        guard let at = screen.lastIndex(where: { $0.contains("Effort") && $0.contains("◂") }), at + 1 < screen.count else { return nil }
        var dots: [(column: Int, element: Character)] = []
        var dotCol = 0
        for ch in screen[at] {
            if ch == "\t" {
                dotCol = ((dotCol / 8) + 1) * 8
                continue
            }
            if "●◉○".contains(ch) { dots.append((dotCol, ch)) }
            dotCol += 1
        }
        guard !dots.isEmpty else { return nil }
        // Labels sit under widely spaced dots; split on a gap of two or more visual columns so a multi-word label like "Extra High" stays together.
        var names: [(text: String, center: Double)] = []
        var col = 0
        var word = ""
        var startCol: Int?
        var lastNonSpaceCol = 0
        var gap = 0
        func flush() {
            guard let from = startCol, !word.isEmpty else { return }
            let trimmedWord = word.trimmingCharacters(in: .whitespaces)
            if !trimmedWord.isEmpty {
                names.append((trimmedWord, Double(from + lastNonSpaceCol) / 2))
            }
            word = ""
            startCol = nil
            gap = 0
        }
        for ch in screen[at + 1] {
            if ch == "\t" {
                let nextCol = ((col / 8) + 1) * 8
                let advance = nextCol - col
                if startCol != nil {
                    gap += advance
                    if gap >= 2 { flush() } else { word.append(" ") }
                }
                col = nextCol
            } else if ch == " " {
                if startCol != nil {
                    gap += 1
                    if gap >= 2 { flush() } else { word.append(" ") }
                }
                col += 1
            } else {
                if startCol == nil { startCol = col }
                word.append(ch)
                lastNonSpaceCol = col
                gap = 0
                col += 1
            }
        }
        flush()
        guard !names.isEmpty else { return nil }
        var labels: [String] = []
        guard dots.filter({ $0.element == "◉" }).count == 1 else { return nil }
        var selected = 0
        for (position, dot) in dots.enumerated() {
            guard let nearest = names.min(by: { abs($0.center - Double(dot.column)) < abs($1.center - Double(dot.column)) }) else { return nil }
            labels.append(nearest.text)
            if dot.element == "◉" { selected = position }
        }
        // Duplicate labels mean column alignment failed; refuse rather than stepping to the wrong effort.
        guard Set(labels.map(key)).count == labels.count else { return nil }
        return Slider(labels: labels, selected: selected)
    }

    // MARK: Result lines

    /// The `⎿  Model set to …` answers under `> /model` (oldest first).
    public static func replies(_ screen: [String]) -> [String] {
        let lines = trimmed(screen)
        var found: [String] = []
        for (index, line) in lines.enumerated() where line.hasPrefix("> /model") && index + 1 < lines.count {
            let next = lines[index + 1]
            if next.hasPrefix("⎿") { found.append(String(next.dropFirst()).trimmingCharacters(in: .whitespaces)) }
        }
        return found
    }

    static func key(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// Antigravity 1.6.4 dropped the `4` from Gemini model labels (`Gemini 4 Neon` → `Gemini Neon`, etc.).
    /// Bidirectional normalized-key aliases keep existing 1.5 presets working on 1.6.4 and new 1.6.4 starter presets
    /// working on 1.5 while always preferring an exact row match.
    public static let renamedModelAliases: [String: String] = [
        "gemini4neon": "geminineon",
        "geminineon": "gemini4neon",
        "gemini4carbon": "geminicarbon",
        "geminicarbon": "gemini4carbon",
        "gemini4hydrogen": "geminihydrogen",
        "geminihydrogen": "gemini4hydrogen",
    ]

    /// Resolves `wanted` against visible picker rows: exact normalized match first, then `renamedModelAliases`
    /// only when it identifies a single unambiguous row.
    public static func matchRow(named wanted: String, in rows: [Row]) -> Row? {
        let wantedKey = key(wanted)
        let exact = rows.filter { key($0.name) == wantedKey }
        if exact.count == 1 { return exact[0] }
        if exact.count > 1 { return nil }
        guard let alias = renamedModelAliases[wantedKey] else { return nil }
        let aliased = rows.filter { key($0.name) == alias }
        return aliased.count == 1 ? aliased[0] : nil
    }
}

/// The `model` key of `~/.gemini/antigravity-cli/settings.json`.
public struct AntigravityDefaults: Sendable {
    public let url: URL

    public init(url: URL = AntigravityDefaults.defaultURL) { self.url = url }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity-cli/settings.json")
    }

    public func snapshot() -> DefaultsSnapshot { DefaultsFile.snapshot(url) }

    public enum Outcome: Equatable, Sendable {
        case unchanged
        case restored
        case failed(String)
    }

    /// Restores only the model-related keys to their pre-switch values (`DefaultsFile.restoreJSON`). If the file did not exist before the switch, those keys are removed, and if nothing is left the file is removed too.
    public func restore(to snapshot: DefaultsSnapshot) -> Outcome {
        switch DefaultsFile.restoreJSON(url: url, keys: ["model"], to: snapshot, pretty: true, name: "antigravity") {
        case .unchanged: return .unchanged
        case .restored: return .restored
        case .failed(let reason): return .failed(reason)
        }
    }

    public func restore(to before: Data) -> Outcome { restore(to: .content(before)) }
}

public struct AntigravityDriver {
    public let io: TerminalIO
    public let sleep: (Int) -> Void
    public let defaults: AntigravityDefaults
    public let keepDefaults: Bool
    public let stillInFront: () -> Bool

    public init(io: TerminalIO, sleep: @escaping (Int) -> Void, defaults: AntigravityDefaults = AntigravityDefaults(),
                keepDefaults: Bool, stillInFront: @escaping () -> Bool = { true }) {
        self.io = io
        self.sleep = sleep
        self.defaults = defaults
        self.keepDefaults = keepDefaults
        self.stillInFront = stillInFront
    }

    private func requireInFront() throws {
        guard stillInFront() else {
            throw SlashCommandError(Switcher.leftTheFront, reason: .targetMoved)
        }
    }

    public struct Outcome: Sendable {
        public let confirmations: [String]
        public let warning: String?
    }

    private func poll(timeoutMs: Int, _ condition: ([String]) -> Bool) throws -> [String]? {
        let started = DispatchTime.now()
        var simulated = 0
        while true {
            guard let screen = io.freshSnapshot() else {
                if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
                throw SlashCommandError(loc("Stopped: could not read the Antigravity terminal screen."), reason: .screenUnreadable)
            }
            if condition(screen.lines) { return screen.lines }
            let real = Int((DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000)
            if max(real, simulated) >= timeoutMs { return nil }
            sleep(Runner.pollMs)
            simulated += Runner.pollMs
        }
    }

    /// If the picker is open, closes it with Esc, and if the text we typed remains in the input line, clears it.
    /// Returns true if we verified the picker is closed and the input box is back and idle.
    @discardableResult
    private func back(clearing leftover: String? = nil) -> Bool {
        guard io.lastFailure == nil, stillInFront() else { return false }
        var closedPicker = false
        for _ in 0..<2 {
            guard let lines = io.freshSnapshot()?.lines, AntigravityDriverHelper.pickerOpen(lines), stillInFront() else { break }
            try? io.sendCancel(.escape, expect: { $0.isPicker })
            _ = try? poll(timeoutMs: 1000) { !AntigravityDriverHelper.pickerOpen($0) }
            closedPicker = true
        }
        if let leftover, let lines = io.freshSnapshot()?.lines, let now = AgyScreen.draft(lines), !now.isEmpty, leftover.hasPrefix(now) {
            for _ in 0..<(now.count + 1) {
                guard stillInFront() else { return false }
                try? io.press(.backspace)
            }
        }
        guard closedPicker, let after = io.freshSnapshot()?.lines else { return false }
        return !AntigravityDriverHelper.pickerOpen(after) && AgyScreen.idle(after)
    }

    public func apply(_ preset: AgentPreset) throws -> Outcome { try guarded { try applyUnguarded(preset, before: $0) } }

    /// Raises or lowers only the effort by one step, leaving the model as is.
    public func stepEffort(up: Bool) throws -> Outcome { try guarded { try stepEffortUnguarded(up: up, before: $0) } }

    /// Whichever step it was thrown from — including when the screen could not be read after confirming — it restores the new-session default to its pre-switch value and then reports the failure.
    private func guarded(_ body: (DefaultsSnapshot?) throws -> Outcome) throws -> Outcome {
        let before = keepDefaults ? defaults.snapshot() : nil
        // If the pre-switch value could not be read, it cannot be restored — stop before sending anything. (A file that "did not exist" is fine: it is removed again at the end.)
        try DefaultsFile.refuseIfUnreadable(before, name: "antigravity")
        do {
            return try body(before)
        } catch {
            if let before {
                _ = defaults.restore(to: before)
                sleep(250)
                _ = defaults.restore(to: before)
            }
            if let reason = io.lastFailure { throw SlashCommandError(reason, reason: .targetMoved) }
            throw error
        }
    }

    private func applyUnguarded(_ preset: AgentPreset, before: DefaultsSnapshot?) throws -> Outcome {
        try start()
        func fail(_ message: String, leftover: String? = nil, reason: SlashCommandError.Reason = .agentUIChanged) -> SlashCommandError {
            let backedOut = back(clearing: leftover)
            var error = SlashCommandError(message, reason: reason)
            error.cleanlyAborted = backedOut
            return error
        }
        try openPicker(failure: { fail($0, leftover: $1) })
        guard let picker = AgyScreen.picker(try readScreen()) else { throw fail(loc("Could not read the Antigravity picker.")) }
        guard let target = AgyScreen.matchRow(named: preset.model, in: picker.rows) else {
            let available = picker.rows.map(\.name).joined(separator: ", ")
            throw fail(loc("'%@' is not in the Antigravity model list. Available: %@", preset.model, available), reason: .presetInvalid).quoting([available])
        }
        try moveCursor(to: target.name, failure: { fail($0, leftover: $1) })
        let fresh = try readScreen()
        guard let movedPicker = AgyScreen.picker(fresh) else {
            throw fail(loc("Could not read the Antigravity picker."))
        }
        if let slider = movedPicker.slider {
            func effortKey(_ text: String) -> String {
                let k = AgyScreen.key(text)
                return k == "extrahigh" ? "xhigh" : k
            }
            guard let wanted = slider.labels.firstIndex(where: { effortKey($0) == effortKey(preset.effort) }) else {
                let labels = slider.labels.joined(separator: ", ")
                throw fail(loc("Antigravity '%@' has no effort '%@' (%@).", target.name, preset.effort, labels), reason: .presetInvalid).quoting([target.name, labels])
            }
            try moveEffort(to: wanted, failure: { fail($0, leftover: $1) })
        } else if AgyScreen.hasEffortLine(fresh) {
            throw fail(loc("Could not read the Antigravity effort slider."))
        }
        return try confirm(name: target.name, before: before, failure: { fail($0, leftover: $1) })
    }

    /// Raises or lowers only the effort by one step, leaving the model as is. The picker's initial cursor and slider are the current model and effort.
    private func stepEffortUnguarded(up: Bool, before: DefaultsSnapshot?) throws -> Outcome {
        try start()
        func fail(_ message: String, leftover: String? = nil, reason: SlashCommandError.Reason = .agentUIChanged) -> SlashCommandError {
            let backedOut = back(clearing: leftover)
            var error = SlashCommandError(message, reason: reason)
            error.cleanlyAborted = backedOut
            return error
        }
        try openPicker(failure: { fail($0, leftover: $1) })
        let screen = try readScreen()
        guard let picker = AgyScreen.picker(screen),
              let current = picker.rows.first(where: \.current), picker.rows.first(where: \.cursor)?.name == current.name else {
            throw fail(loc("Nothing was changed: the Antigravity picker's cursor is not on the current model."))
        }
        guard let slider = picker.slider else {
            if AgyScreen.hasEffortLine(screen) { throw fail(loc("Could not read the Antigravity effort slider.")) }
            throw fail(loc("Antigravity '%@' has no effort to change.", current.name), reason: .presetInvalid).quoting([current.name])
        }
        let next = slider.selected + (up ? 1 : -1)
        guard slider.labels.indices.contains(next) else {
            var error = fail(up ? loc("Already at the highest level (%@).", slider.labels[slider.selected]) : loc("Already at the lowest level (%@).", slider.labels[slider.selected]), reason: .agentRefused)
                .quoting([slider.labels[slider.selected]])
            error.nothingToDo = true
            if let reason = io.lastFailure { throw SlashCommandError(reason, reason: .targetMoved) }
            throw error
        }
        try moveEffort(to: next, failure: { fail($0, leftover: $1) })
        return try confirm(name: current.name, before: before, failure: { fail($0, leftover: $1) })
    }

    // MARK: Steps

    private func start() throws {
        guard let first = io.freshSnapshot() else {
            if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
            throw SlashCommandError(loc("Not switched: could not read the Antigravity terminal screen."), reason: .screenUnreadable)
        }
        guard AgyScreen.idle(first.lines) else {
            if let draft = AgyScreen.draft(first.lines), !draft.isEmpty {
                throw SlashCommandError(loc("Not switched: there is text in the Antigravity input box. Send or clear it, then press again."), reason: .draftBlocks)
            }
            throw SlashCommandError(loc("Not switched: the Antigravity input box is not visible, or it is working."), reason: .agentNotReady)
        }
    }

    private func openPicker(failure: (String, String?) -> SlashCommandError) throws {
        try requireInFront()
        try io.sendText("/model")
        guard (try poll(timeoutMs: 1500) { AgyScreen.draft($0) == "/model" }) != nil else {
            throw failure(loc("Nothing was sent: the command did not appear in the Antigravity input box."), "/model")
        }
        try requireInFront()
        try io.sendCommit(.enter, expect: { $0.isInput })
        guard (try poll(timeoutMs: 3000) { AgyScreen.picker($0) != nil }) != nil else {
            throw failure(loc("The Antigravity model picker did not open."), "/model")
        }
    }

    /// The screen now. A screen that cannot be read stops the switch here: it is never taken for an empty one, so no key follows it.
    private func readScreen() throws -> [String] {
        guard let screen = io.freshSnapshot() else {
            if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
            throw SlashCommandError(loc("Stopped: could not read the Antigravity terminal screen."), reason: .screenUnreadable)
        }
        return screen.lines
    }

    private func moveCursor(to name: String, failure: (String, String?) -> SlashCommandError) throws {
        for _ in 0..<14 {
            guard let picker = AgyScreen.picker(try readScreen()) else { throw failure(loc("The Antigravity picker closed."), nil) }
            guard let from = picker.rows.firstIndex(where: \.cursor), let to = picker.rows.firstIndex(where: { $0.name == name }) else {
                throw failure(loc("Could not find the '%@' row in the Antigravity picker.", name), nil).quoting([name])
            }
            if from == to { return }
            try requireInFront()
            try io.sendNavigate(to > from ? .down : .up)
            sleep(40)
        }
        throw failure(loc("Could not move the cursor to the '%@' row in the Antigravity picker.", name), nil).quoting([name])
    }

    /// Sets the slider to the `target`-th step. Re-reads after each press to confirm — it does not press further at the end.
    private func moveEffort(to target: Int, failure: (String, String?) -> SlashCommandError) throws {
        for _ in 0..<8 {
            guard let slider = AgyScreen.picker(try readScreen())?.slider else { throw failure(loc("Could not read the Antigravity effort slider."), nil) }
            if slider.selected == target { return }
            try requireInFront()
            try io.sendNavigate(target > slider.selected ? .right : .left)
            _ = try poll(timeoutMs: 800) { AgyScreen.picker($0)?.slider?.selected != slider.selected }
        }
        throw failure(loc("Could not set the Antigravity effort slider."), nil)
    }

    private func confirm(name: String, before: DefaultsSnapshot?, failure: (String, String?) -> SlashCommandError) throws -> Outcome {
        let fresh = try readScreen()
        guard let picker = AgyScreen.picker(fresh) else {
            throw failure(loc("Could not read the Antigravity picker."), nil)
        }
        guard let cursor = picker.rows.first(where: \.cursor), cursor.name == name else {   // the same test `moveCursor` uses
            throw failure(loc("Could not move the cursor to the '%@' row in the Antigravity picker.", name), nil).quoting([name])
        }
        let repliesBefore = AgyScreen.replies(fresh)
        try requireInFront()
        try io.sendCommit(.enter, expect: { $0.isPicker })
        guard let lines = try poll(timeoutMs: 4000, { lines in
            guard AgyScreen.idle(lines) else { return false }
            let replies = AgyScreen.replies(lines)
            guard let last = replies.last, last.hasPrefix("Model set to ") else { return false }
            return replies.count > repliesBefore.count || last != repliesBefore.last
        }), let reply = AgyScreen.replies(lines).last else {
            throw failure(loc("Stopped: Antigravity did not respond to the model switch."), nil)
        }
        guard AgyScreen.key(reply).hasPrefix(AgyScreen.key("Model set to " + name)) else {
            throw failure(loc("Antigravity says it switched to a different model: %@", reply), nil).quoting([reply])
        }
        var warning: String?
        if let before {
            if case .failed(let reason) = defaults.restore(to: before) { warning = loc("Could not put back the default for new sessions: %@", reason) }
            sleep(250)
            if case .failed(let reason) = defaults.restore(to: before) { warning = loc("Could not put back the default for new sessions: %@", reason) }
        }
        return Outcome(confirmations: [reply], warning: warning)
    }
}

enum AntigravityDriverHelper {
    static func pickerOpen(_ lines: [String]) -> Bool { AgyScreen.picker(lines) != nil }
}
