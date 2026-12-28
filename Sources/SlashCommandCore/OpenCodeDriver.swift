import Foundation

// Switch model and variant (effort) with opencode (1.18.35 · 2.0.25).
//
// Measured 2026-10-07 (in a separately opened test terminal):
// - `/models` opens a «Select model» dialog. Typing filters by «name + provider» (a line like `GLM-5.3-Flash OpenCode Go` leaves one row),
//   and after filtering the top row is selected (the cursor is shown only by color, so «top row» is the basis, not text). `●` marks the current model. Enter picks.
// - `/variants` opens «Select variant» (Default · low · high · max etc., per model). Picking changes the `Build · <model> <provider> · <variant>` line inside the input box.
//   Picking a model with no remembered variant opens the variant dialog automatically.
// - 🔴 Both save the «new-session default» in `~/.local/state/opencode/model.json` as `recent` (the model used last) and `variant` (the variant per model).
//   There is no "this session only", so after switching only those two keys are put back to their values from before.
// - While working, the line below the input box is `esc interrupt`. The input box still looks empty.
//
// Measured 2026-10-11/12 on a test Mac (2.0.25, in a separately opened test session):
// - With two or more providers, filtering is by «name + provider» as before, and the filtered rows have a provider column on the right.
//   With only one provider, filtering is by name alone (`Big Pickle OpenCode Zen` → `No results found`, `Big Pickle` → one row) and rows have no provider column.
//   Even then the current model's row has `●` (`● Big Pickle        Free`).
// - The order of filtered rows is not «most similar first»: typing `GLM-5.3 OpenCode Go` puts `GLM-5.3-Flash` on top and `GLM-5.3` second.
//   Right after filtering the cursor is on the top row and each ↓ moves down one row (choosing the second and third rows 6 times each landed on that row 6 times).
// - The bottom line of the dialog is `Connect an integration ctrl+a  Favorite ctrl+f` (`View all integrations ctrl+a` with one provider).
//
// Measured 2026-12-03 (2.4.3, in a separately opened test session):
// - The model dialog has no title any more: its top line is the search field (`Search models   esc` while empty, the typed text after that),
//   the rows follow after one blank line, and the bottom line is `connect integration ctrl+a   favorite ctrl+f`. Filtered rows read `GLM-5.3 OpenCode Go`.
// - The variant dialog keeps its title (`Select variant   esc`) but has no search field, and typing does not filter it.
// - In both, the cursor is visible as text: `┃` four columns left of the row text. `▪` two columns left marks the current model or variant.
//   So the app moves until the cursor is on the wanted row and reads it before Enter, instead of counting rows.

public enum OpenCodeScreen {
    public struct Row: Equatable, Sendable {
        /// In the form `GLM-5.3-Flash OpenCode Go` (name + provider).
        public let text: String
        public let current: Bool
        /// The cursor is on this row (2.4 shows it as `┃` left of the row; earlier versions show it by color only, so this is always false there).
        public var cursor: Bool = false
    }

    static func trimmed(_ screen: [String]) -> [String] {
        var lines = screen.map { $0.trimmingCharacters(in: .whitespaces) }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    // MARK: input box

    /// The input box = `┃` lines + the `╹▀▀▀` border below them. The bottom four lines (margin · input · margin · `Build · model · variant`) are the box.
    /// When the slash-command list is up, its lines also start with `┃` and attach above.
    static func box(_ screen: [String]) -> (input: String, model: String, popup: Bool, footer: String)? {
        let lines = screen.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let border = lines.lastIndex(where: { $0.hasPrefix("╹▀") }) else { return nil }
        var rows: [String] = []
        var index = border - 1
        while index >= 0, lines[index].hasPrefix("┃") {
            rows.insert(String(lines[index].dropFirst()).trimmingCharacters(in: .whitespaces), at: 0)
            index -= 1
        }
        guard rows.count >= 4, let model = rows.last, model.contains(" · ") else { return nil }
        let input = rows[rows.count - 3]
        let popup = rows.dropLast(4).contains { !$0.isEmpty }
        let footer = lines[(border + 1)...].first { !$0.isEmpty } ?? ""
        return (input, model, popup, footer)
    }

    /// Placeholder of an empty input box: `Ask anything… "Fix broken tests"`. The example inside the quotes differs by version and each time it appears
    /// (measured 2026-10-11, 2.0.25: `"Fix a TODO in the codebase"`), so match by shape.
    static func isPlaceholder(_ input: String) -> Bool {
        input.range(of: #"^Ask anything… ".*"$"#, options: .regularExpression) != nil
    }

    /// (title, column where the title starts) from a dialog's header line. The header looks like `Select model        esc`, and during a conversation the conversation text overlaps on its left
    /// (measured 2026-10-07), so look for `Select …  esc` «inside» the line, not at its start.
    static func dialogHeader(_ line: String) -> (title: String, column: Int)? {
        guard let start = line.range(of: "Select ") ?? line.range(of: "Commands") else { return nil }
        let tail = line[start.lowerBound...].trimmingCharacters(in: .whitespaces)
        guard tail.hasSuffix("esc"), tail.range(of: #"^(Select [A-Za-z ]+?|Commands)\s{2,}esc$"#, options: .regularExpression) != nil else { return nil }
        let title = String(tail.dropLast(3)).trimmingCharacters(in: .whitespaces)
        return (title, cellColumn(of: start, in: line))
    }

    /// The screen column (cells, not characters) where `range` starts. Conversation text to the left of a floating dialog may hold wide characters
    /// (Hangul, Han, emoji) that take two cells each, so a character count would point at the wrong column.
    static func cellColumn(of range: Range<String.Index>, in line: String) -> Int {
        CharacterWidth.cells(String(line[..<range.lowerBound]), ambiguousIsDoubleWidth: false)
    }

    /// The line laid out by screen cells: a wide character is followed by a `\0` placeholder for its second cell.
    static func cells(_ line: String) -> [Character] {
        var out: [Character] = []
        for character in line {
            out.append(character)
            let width = CharacterWidth.cells(String(character), ambiguousIsDoubleWidth: false)
            if width > 1 { out.append(contentsOf: repeatElement("\0", count: width - 1)) }
        }
        return out
    }

    /// The «No variants available» notice (shown instead of a dialog when `/variants` is typed on a model with no variants; 2.0.25).
    /// To tell it from the same text in the conversation, the notice box's border (`┃ … ┃`) is checked too.
    static func noVariants(_ screen: [String]) -> Bool {
        screen.contains { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            return text.hasPrefix("┃") && text.hasSuffix("┃") && text.contains("No variants available")
        }
    }

    /// Whether the model dialog, the variant dialog or the command palette is up.
    static func dialogTitle(_ screen: [String]) -> String? {
        if let dialog = dialog24(screen) { return dialog.title }
        return screen.lazy.compactMap { dialogHeader($0)?.title }.first
    }

    /// The text of `line` from `column` on (the dialog floats over the input box and the conversation, which overlap on its left).
    static func text(_ line: String, from column: Int) -> String {
        let chars = cells(line)
        guard column >= 0, chars.count > column else { return "" }
        return String(chars[column...].filter { $0 != "\0" }).trimmingCharacters(in: .whitespaces)
    }

    static func character(_ line: String, at column: Int) -> Character? {
        let chars = cells(line)
        return column >= 0 && column < chars.count ? chars[column] : nil
    }

    /// Whether the open dialog has the 2.4 layout, even when its cursor mark cannot be read: the model dialog has `connect integration ctrl+a` below it,
    /// and the variant dialog marks the current variant with `▪` two columns left of a row (earlier versions put `●` inside the row text).
    /// In this layout Enter is pressed only after seeing the cursor on the wanted row.
    static func layout24(_ screen: [String]) -> Bool {
        // The model dialog: its own footer under its own search field (`dialog24`), not the same words quoted in the conversation.
        if screen.contains(where: { $0.contains("connect integration ctrl+a") }), let open = dialog24(screen), open.title == "Select model" { return true }
        guard let found = screen.firstIndex(where: { dialogHeader($0)?.title == "Select variant" }), let parsed = dialogHeader(screen[found]) else { return false }
        return screen[(found + 1)...].prefix(12).contains { character($0, at: parsed.column - 4) == "┃" || character($0, at: parsed.column - 2) == "▪" }
    }

    /// The 2.4 dialogs (see the notes at the top). nil for the layout of earlier versions.
    static func dialog24(_ screen: [String]) -> (title: String, search: String, rows: [Row])? {
        var title: String
        var search: String
        var header: Int
        var column: Int
        if let footer = screen.lastIndex(where: { $0.contains("connect integration ctrl+a") }),
           let start = screen[footer].range(of: "connect integration ctrl+a") {
            column = cellColumn(of: start, in: screen[footer])
            guard let found = screen[..<footer].lastIndex(where: { text($0, from: column).range(of: #"\s{2,}esc$"#, options: .regularExpression) != nil }) else { return nil }
            header = found
            let field = String(text(screen[header], from: column).dropLast(3)).trimmingCharacters(in: .whitespaces)
            // An earlier version's `Select model … esc` title is not a 2.4 search field (the footer words would then be quoted text below that dialog).
            guard !field.hasPrefix("Select "), text(screen[footer], from: column).hasPrefix("connect integration ctrl+a") else { return nil }
            title = "Select model"
            search = field == "Search models" ? "" : field
        } else if let found = screen.firstIndex(where: { dialogHeader($0)?.title == "Select variant" }), let parsed = dialogHeader(screen[found]) {
            header = found
            column = parsed.column
            title = parsed.title
            search = ""
            // 2.4 only: no search field, and the cursor mark left of a row.
            let below = screen[(found + 1)...].prefix(12)
            guard !below.contains(where: { text($0, from: column) == "Search" }),
                  below.contains(where: { character($0, at: column - 4) == "┃" }) else { return nil }
        } else {
            return nil
        }
        var rows: [Row] = []
        var index = header + 1
        while index < screen.count, text(screen[index], from: column).isEmpty { index += 1 }
        while index < screen.count {
            let line = screen[index]
            let body = text(line, from: column)
            if body.isEmpty || isDialogFooter(body) || body == "No results found" { break }
            rows.append(Row(text: normalizeRow(body), current: character(line, at: column - 2) == "▪", cursor: character(line, at: column - 4) == "┃"))
            index += 1
        }
        return (title, search, rows)
    }

    public static func idle(_ screen: [String]) -> Bool {
        guard dialogTitle(screen) == nil, let box = box(screen), !box.popup else { return false }
        guard box.input.isEmpty || isPlaceholder(box.input) else { return false }
        return !isBusy(footer: box.footer)
    }

    /// While working, the line below the box is `⬝■■■■■■⬝  esc interrupt`. In a narrow window the hint on the right is cut off, so match the shape «progress bar + esc», not the whole text.
    static func isBusy(footer: String) -> Bool {
        footer.contains("interrupt") || footer.range(of: #"^[⬝■▪\s]+esc\b"#, options: .regularExpression) != nil
    }

    public static func draft(_ screen: [String]) -> String? {
        guard let box = box(screen) else { return nil }
        return isPlaceholder(box.input) ? "" : box.input
    }

    /// (model, variant) from the model line of the input box (`Build · GLM-5.3-Flash OpenCode Go · high`).
    public static func status(_ screen: [String]) -> (model: String, variant: String?)? {
        guard let line = box(screen)?.model else { return nil }
        // A branch name is attached at the right end of the line (`… · high          example/feature`); anything after a gap of two or more columns is dropped.
        let parts = line.components(separatedBy: " · ").map { ($0.components(separatedBy: "  ").first ?? $0).trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2 else { return nil }
        return (parts[1], parts.count >= 3 ? parts[2] : nil)
    }

    // MARK: dialog

    /// The search field text and rows of the open dialog (`Select model` · `Select variant`). The dialog floats in the center, so the input box's `┃` overlaps on its left;
    /// read only from the header's column to the right.
    public static func dialog(_ screen: [String]) -> (title: String, search: String, rows: [Row])? {
        if let dialog = dialog24(screen) { return dialog }
        guard let titleIndex = screen.firstIndex(where: { dialogHeader($0).map { $0.title.hasPrefix("Select ") } == true }),
              let header = dialogHeader(screen[titleIndex]) else { return nil }
        let column = header.column - 2
        func cut(_ line: String) -> String { text(line, from: column) }
        let title = header.title
        // During a conversation there are blank lines (margins) between the header, the search field and the rows: the first non-blank line is the search field, and from the next non-blank line up to a blank line are the rows.
        var index = titleIndex + 1
        func nextNonBlank() -> String? {
            while index < screen.count {
                let text = cut(screen[index])
                index += 1
                if !text.isEmpty { return text }
            }
            return nil
        }
        guard let search = nextNonBlank() else { return nil }
        var rows: [Row] = []
        if var text = nextNonBlank() {
            // If nothing is filtered, a single `No results found` line takes the place of the rows. The hint line at the bottom is not a row either.
            while !isDialogFooter(text), text != "No results found" {
                var current = false
                if text.hasPrefix("●") { current = true; text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
                rows.append(Row(text: normalizeRow(text), current: current))
                guard index < screen.count else { break }
                let following = cut(screen[index])
                index += 1
                if following.isEmpty { break }
                text = following
            }
        }
        return (title, search, rows)
    }

    /// The hint line at the bottom of the dialog: `Connect provider …` (1.x) · `Connect an integration ctrl+a  Favorite ctrl+f` · `View all integrations ctrl+a` (2.x).
    static func isDialogFooter(_ text: String) -> Bool {
        text.hasPrefix("Connect provider") || text.hasPrefix("Connect an integration") || text.hasPrefix("View all integrations")
            || text.hasPrefix("connect integration")
    }

    /// `GLM-5.3-Flash (Favorite)        OpenCode Go` → `GLM-5.3-Flash OpenCode Go`.
    static func normalizeRow(_ text: String) -> String {
        var parts = text.components(separatedBy: "  ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let first = parts.first, first.hasSuffix("(Favorite)") { parts[0] = String(first.dropLast("(Favorite)".count)).trimmingCharacters(in: .whitespaces) }
        // The value column at the far right (`Free`, `$0.50`) is not part of the model's name; it does not appear on the input box's model line either.
        // (Measured 2026-10-08: in the unfiltered list a free model's row has a separate `Free` column on the right. A Free «inside» a name is separated by a single space, so it does not split off.)
        if parts.count >= 2, let last = parts.last, last == "Free" || last.range(of: #"^\$\d"#, options: .regularExpression) != nil { parts.removeLast() }
        return parts.joined(separator: " ")
    }

    static func key(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}

/// The two keys `recent` and `variant` of `~/.local/state/opencode/model.json`.
public struct OpenCodeDefaults: Sendable {
    public let url: URL

    public init(url: URL = OpenCodeDefaults.defaultURL) { self.url = url }

    /// opencode keeps its state in `$XDG_STATE_HOME/opencode/` (`~/.local/state` if unset).
    public static var defaultURL: URL { url(stateHome: nil, environment: ProcessInfo.processInfo.environment) }

    static func url(stateHome: String?, environment: [String: String]) -> URL {
        let home = stateHome ?? environment["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : $0 }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state").path
        return URL(fileURLWithPath: home).appendingPathComponent("opencode/model.json")
    }

    /// The state folders used by running opencode processes (distinct ones only). If `orcaHandle` is given, narrows to the processes of that Orca terminal.
    /// Looks at the environment of «that session», not Slash Command's own: for a session started with XDG_STATE_HOME changed in the shell, the defaults file is there too.
    static func stateHomes(processes: [(arguments: [String], environment: [String])], orcaHandle: String?) -> [String] {
        var candidates = processes.filter { AgentProcesses.agent(forCommandLine: $0.arguments.joined(separator: " ")) == .opencode }
        if let orcaHandle {
            let narrowed = candidates.filter { $0.environment.contains("ORCA_TERMINAL_HANDLE=\(orcaHandle)") }
            if !narrowed.isEmpty { candidates = narrowed }
        }
        func value(_ name: String, in environment: [String]) -> String? {
            environment.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        let homes = candidates.map { process -> String in
            if let state = value("XDG_STATE_HOME", in: process.environment) { return state }
            let home = value("HOME", in: process.environment) ?? FileManager.default.homeDirectoryForCurrentUser.path
            return home + "/.local/state"
        }
        return Array(Set(homes)).sorted()
    }

    /// The defaults file of that session. If the sessions use different state folders and we cannot narrow it down, throw, so we never claim to have «protected» the wrong file.
    static func resolve(processes: [(arguments: [String], environment: [String])], orcaHandle: String?,
                        environment: [String: String] = ProcessInfo.processInfo.environment) throws -> OpenCodeDefaults {
        // If `orcaHandle` is given but that terminal has no opencode process, do not substitute another session's.
        if let orcaHandle, !processes.contains(where: { $0.environment.contains("ORCA_TERMINAL_HANDLE=\(orcaHandle)") && AgentProcesses.agent(forCommandLine: $0.arguments.joined(separator: " ")) == .opencode }) {
            throw SlashCommandError(loc("Not switched: the OpenCode process of this Orca terminal was not found, so there is no telling which state folder's default for new sessions to protect."), reason: .defaultsAtRisk)
        }
        let homes = stateHomes(processes: processes, orcaHandle: orcaHandle)
        switch homes.count {
        case 0:
            // The session's process was not found: nothing says our environment's folder is that session's folder. Stop rather than claim to have «protected» the wrong file.
            throw SlashCommandError(loc("Not switched: the process of the OpenCode session was not found, so there is no telling which state folder's default for new sessions to protect."), reason: .defaultsAtRisk)
        case 1: return OpenCodeDefaults(url: url(stateHome: homes[0], environment: environment))
        default:
            throw SlashCommandError(loc("Not switched: the OpenCode sessions use different state folders (XDG_STATE_HOME), so there is no telling whose default for new sessions to protect (%@).", homes.joined(separator: ", ")), reason: .defaultsAtRisk)
        }
    }

    /// `recent` (the model new sessions start on) and `variant` (one saved variant per model) are put back.
    static let keys = ["recent", "variant"]
    /// OpenCode 2.4 applies a change to that file to running sessions (measured 2026-12-03, 2.4.3: putting back `deepseek…: high` turned the session
    /// just switched to `low` back to `high`). With the 2.4 dialogs only `recent` is put back, so the variant a switch chose stays saved for that model,
    /// as when you choose it in OpenCode yourself.
    static let keys24 = ["recent"]

    public func snapshot() -> DefaultsSnapshot { DefaultsFile.snapshot(url) }

    public enum Outcome: Equatable, Sendable {
        case unchanged
        case restored
        case failed(String)
    }

    /// Puts only the model-related keys back to their pre-switch values (`DefaultsFile.restoreJSON`). If the file did not exist before the switch, those keys are removed, and if nothing is left the file is removed too.
    public func restore(to snapshot: DefaultsSnapshot, layout24: Bool = false) -> Outcome {
        switch DefaultsFile.restoreJSON(url: url, keys: layout24 ? OpenCodeDefaults.keys24 : OpenCodeDefaults.keys, to: snapshot, pretty: false, name: "opencode") {
        case .unchanged: return .unchanged
        case .restored: return .restored
        case .failed(let reason): return .failed(reason)
        }
    }

    public func restore(to before: Data) -> Outcome { restore(to: .content(before)) }
}

public struct OpenCodeDriver {
    /// Whether a 2.4 dialog was seen during this switch (decides which keys of the defaults file are put back).
    private final class Seen { var layout24 = false }
    private let seen = Seen()

    public let io: TerminalIO
    public let sleep: (Int) -> Void
    public let defaults: OpenCodeDefaults
    public let keepDefaults: Bool
    public let stillInFront: () -> Bool

    public init(io: TerminalIO, sleep: @escaping (Int) -> Void, defaults: OpenCodeDefaults = OpenCodeDefaults(),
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
                throw SlashCommandError(loc("Stopped: could not read the OpenCode terminal screen."), reason: .screenUnreadable)
            }
            if !seen.layout24, OpenCodeScreen.layout24(screen.lines) { seen.layout24 = true }
            if condition(screen.lines) { return screen.lines }
            let real = Int((DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000)
            if max(real, simulated) >= timeoutMs { return nil }
            sleep(Runner.pollMs)
            simulated += Runner.pollMs
        }
    }

    /// The screen now. A screen that cannot be read stops the switch here: it is never taken for an empty one, so no key follows it.
    private func readScreen() throws -> [String] {
        guard let screen = io.freshSnapshot() else {
            if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
            throw SlashCommandError(loc("Stopped: could not read the OpenCode terminal screen."), reason: .screenUnreadable)
        }
        return screen.lines
    }

    /// Closes open dialogs with Esc (at most 3 times) and erases text we wrote in the input box if any is left.
    /// Returns true if a dialog was closed and the input box is verified back and idle.
    @discardableResult
    private func back(clearing leftover: String? = nil) -> Bool {
        guard io.lastFailure == nil, stillInFront() else { return false }
        var closedDialog = false
        for _ in 0..<3 {
            guard let lines = io.freshSnapshot()?.lines, OpenCodeScreen.dialogTitle(lines) != nil, stillInFront() else { break }
            try? io.sendCancel(.escape, expect: { $0.isPicker })
            _ = try? poll(timeoutMs: 800) { OpenCodeScreen.dialogTitle($0) == nil }
            closedDialog = true
        }
        if let leftover, let lines = io.freshSnapshot()?.lines, let now = OpenCodeScreen.draft(lines), !now.isEmpty, leftover.hasPrefix(now) {
            for _ in 0..<(now.count + 1) {
                guard stillInFront() else { return false }
                try? io.press(.backspace)
            }
        }
        guard closedDialog, let after = io.freshSnapshot()?.lines else { return false }
        return OpenCodeScreen.dialogTitle(after) == nil && OpenCodeScreen.idle(after)
    }

    /// Whether the model line, read again now, still shows the model and variant from before anything was sent.
    /// A row chosen with Enter takes effect in the session at once, and closing the dialog that follows does not undo it,
    /// so a failure after that is not "nothing was changed". An unreadable line counts as changed.
    private func unchanged(since shown: (model: String, variant: String?)?) -> Bool {
        guard let shown, let now = io.freshSnapshot().flatMap({ OpenCodeScreen.status($0.lines) }) else { return false }
        return OpenCodeScreen.key(now.model) == OpenCodeScreen.key(shown.model)
            && OpenCodeScreen.key(now.variant ?? "Default") == OpenCodeScreen.key(shown.variant ?? "Default")
    }

    // MARK: switching

    public func apply(_ preset: AgentPreset) throws -> Outcome { try guarded { try applyUnguarded(preset, before: $0) } }

    /// Leaves the model alone and moves only effort up or down by one step.
    public func stepEffort(up: Bool) throws -> Outcome { try guarded { try stepEffortUnguarded(up: up, before: $0) } }

    /// Whichever step it was thrown from, even when the screen could not be read after confirming, restores the new-session default to its pre-switch value and then reports the failure.
    private func guarded(_ body: (DefaultsSnapshot?) throws -> Outcome) throws -> Outcome {
        let before = keepDefaults ? defaults.snapshot() : nil
        // If the pre-switch value could not be read it cannot be restored, so stop before sending anything. (A file that «did not exist» is fine: it is removed again afterwards.)
        try DefaultsFile.refuseIfUnreadable(before, name: "opencode")
        do {
            return try body(before)
        } catch {
            if let before {
                _ = defaults.restore(to: before, layout24: seen.layout24)
                sleep(250)
                _ = defaults.restore(to: before, layout24: seen.layout24)
            }
            if let reason = io.lastFailure { throw SlashCommandError(reason, reason: .targetMoved) }
            throw error
        }
    }

    private func applyUnguarded(_ preset: AgentPreset, before: DefaultsSnapshot?) throws -> Outcome {
        try start()
        var shownBefore: (model: String, variant: String?)?
        func fail(_ message: String, leftover: String? = nil) -> SlashCommandError {
            let backedOut = back(clearing: leftover)
            var error = SlashCommandError(message, reason: .agentUIChanged)
            error.cleanlyAborted = backedOut && unchanged(since: shownBefore)
            return error
        }
        shownBefore = OpenCodeScreen.status(try readScreen())
        let currentModel = shownBefore?.model
        // One space between words, so that the character count matches when erasing words from the text typed in the search field.
        let model = preset.model.split(separator: " ").joined(separator: " ")
        if currentModel.map({ OpenCodeScreen.key($0) }) != OpenCodeScreen.key(model) {
            try pickModel(model, current: currentModel, failure: fail)
        }
        let variant = preset.effort.trimmingCharacters(in: .whitespaces)
        var note: String?
        if !variant.isEmpty {
            // A model with no variants (Big Pickle etc.) is matched by model only; before, it changed the model and still reported failure with «the dialog did not open».
            if try !pickVariant(variant, failure: fail) {
                note = loc("This OpenCode model has no variants, so the effort (%@) was not set.", variant)
            }
        } else if OpenCodeScreen.dialogTitle(try readScreen()) == "Select variant" {
            back()   // A preset that sets no variant: close the automatically opened dialog as is
        }
        let outcome = try finish(before: before, model: model, variant: variant.isEmpty || note != nil ? nil : variant, failure: fail)
        let warnings = [note, outcome.warning].compactMap { $0 }
        return Outcome(confirmations: outcome.confirmations, warning: warnings.isEmpty ? nil : warnings.joined(separator: " "))
    }

    /// Leaves the model alone and moves only variant up or down by one step. The steps are in the order of the `/variants` dialog (Default · low · high · max…).
    private func stepEffortUnguarded(up: Bool, before: DefaultsSnapshot?) throws -> Outcome {
        try start()
        var shownBefore: (model: String, variant: String?)?
        func fail(_ message: String, leftover: String? = nil) -> SlashCommandError {
            let backedOut = back(clearing: leftover)
            var error = SlashCommandError(message, reason: .agentUIChanged)
            error.cleanlyAborted = backedOut && unchanged(since: shownBefore)
            return error
        }
        // Current value: the `●` in the dialog if there is one. A model with no saved variant runs as Default yet has no `●` on any row
        // (measured 2026-10-08: DeepSeek V4 Pro); then the input box's model line is the basis (the row of the variant written there, or the Default row if none).
        shownBefore = OpenCodeScreen.status(try readScreen())
        let shown = shownBefore?.variant
        guard try openVariants(failure: fail) else {
            var error = SlashCommandError(loc("This OpenCode model has no effort levels (it has no variants)."), reason: .presetInvalid, disposition: .nothingToDo)
            error.nothingToDo = true
            if let reason = io.lastFailure { throw SlashCommandError(reason, reason: .targetMoved) }
            throw error
        }
        guard let dialog = OpenCodeScreen.dialog(try readScreen()),
              let at = dialog.rows.firstIndex(where: \.current)
                ?? dialog.rows.firstIndex(where: { OpenCodeScreen.key($0.text) == OpenCodeScreen.key(shown ?? "Default") }) else {
            throw fail(loc("Nothing was changed: could not read the current value in the OpenCode variant dialog."))
        }
        let next = at + (up ? 1 : -1)
        guard dialog.rows.indices.contains(next) else {
            let end = SlashCommandError.alreadyAtEnd(up: up, level: dialog.rows[at].text)
            var error = fail(end.message).with(reason: .agentRefused).logging(end.log)
            error.nothingToDo = true
            if let reason = io.lastFailure { throw SlashCommandError(reason, reason: .targetMoved) }
            throw error
        }
        try chooseInOpenDialog(text: dialog.rows[next].text, failure: fail)
        return try finish(before: before, model: nil, variant: dialog.rows[next].text, failure: fail)
    }

    // MARK: steps

    private func start() throws {
        guard let first = io.freshSnapshot() else {
            if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
            throw SlashCommandError(loc("Not switched: could not read the OpenCode terminal screen."), reason: .screenUnreadable)
        }
        guard OpenCodeScreen.idle(first.lines) else {
            if let draft = OpenCodeScreen.draft(first.lines), !draft.isEmpty {
                throw SlashCommandError(loc("Not switched: there is text in the OpenCode input box. Send or clear it, then press again."), reason: .draftBlocks)
            }
            throw SlashCommandError(loc("Not switched: the OpenCode input box is not visible, or it is working."), reason: .agentNotReady)
        }
    }

    private func openDialog(command: String, title: String, failure: (String, String?) -> SlashCommandError) throws {
        try requireInFront()
        try io.sendText(command)
        guard (try poll(timeoutMs: 1500) { OpenCodeScreen.draft($0) == command }) != nil else {
            throw failure(loc("Nothing was sent: the command did not appear in the OpenCode input box."), command)
        }
        try requireInFront()
        try io.sendCommit(.enter, expect: { $0.isInput })
        guard (try poll(timeoutMs: 3000) { OpenCodeScreen.dialog($0)?.title == title }) != nil else {
            throw failure(loc("The OpenCode '%@' dialog did not open.", title), command)
        }
    }

    /// Opens «Select variant» with `/variants`. If the model has no variants, opencode shows a notice («No variants available») instead of a dialog
    /// and returns to the input box (2.0.25, measured 2026-10-12); then false.
    private func openVariants(failure: (String, String?) -> SlashCommandError) throws -> Bool {
        let command = "/variants"
        try requireInFront()
        try io.sendText(command)
        guard (try poll(timeoutMs: 1500) { OpenCodeScreen.draft($0) == command }) != nil else {
            throw failure(loc("Nothing was sent: the command did not appear in the OpenCode input box."), command)
        }
        // The notice stays for a few seconds. If it was already up before Enter (left over from another model earlier), it is not the reply to this command; then wait only for the dialog.
        // This read is the last one before Enter, so it has to show the command in the input box too, not just the notice.
        let screen = try readScreen()
        guard OpenCodeScreen.draft(screen) == command else {
            throw failure(loc("Nothing was sent: the command did not appear in the OpenCode input box."), command)
        }
        let stale = OpenCodeScreen.noVariants(screen)
        try requireInFront()
        try io.sendCommit(.enter, expect: { $0.isInput })
        func opened(_ lines: [String]) -> Bool { OpenCodeScreen.dialog(lines)?.title == "Select variant" }
        if stale { return try poll(timeoutMs: 1500, opened) != nil }
        guard let lines = try poll(timeoutMs: 3000, { opened($0) || OpenCodeScreen.noVariants($0) }) else {
            throw failure(loc("The OpenCode '%@' dialog did not open.", "Select variant"), command)
        }
        return opened(lines)
    }

    typealias Dialog = (title: String, search: String, rows: [OpenCodeScreen.Row])

    /// The dialog when the search field text has become `text` and the rows read the same twice in a row. The filtered rows can change later than the text.
    private func settled(search text: String) throws -> Dialog? {
        var last: [OpenCodeScreen.Row]?
        let lines = try poll(timeoutMs: 2000) { lines in
            guard let dialog = OpenCodeScreen.dialog(lines), dialog.search.lowercased() == text.lowercased() else { last = nil; return false }
            defer { last = dialog.rows }
            return last == dialog.rows
        }
        return lines.flatMap { OpenCodeScreen.dialog($0) }
    }

    /// Moves down to the filtered row that is «equal» to `text` and picks it with Enter. The cursor is not visible as text: right after filtering it is on the top row
    /// and each ↓ moves down one row (measured). Similar names often come first (`GLM-5.3-Flash` above `GLM-5.3`), so looking only at the top row is not enough.
    /// The caller checks what was picked with the input box's model line.
    /// `preset` is the name from the configured preset when `text` is that name; it is nil when `text` was read from the screen.
    /// The log gets the preset name, the step and the number of rows — never a row read from the screen.
    private func choose(row text: String, in dialog: Dialog, preset: String? = nil, failure: (String, String?) -> SlashCommandError) throws {
        guard let at = dialog.rows.firstIndex(where: { OpenCodeScreen.key($0.text) == OpenCodeScreen.key(text) }) else {
            let shownTop = dialog.rows.first?.text
            let top = shownTop ?? loc("no rows")
            throw failure(loc("Not chosen: the OpenCode dialog has no row '%@' (top row: %@).", text, top), nil)
                .logging("Not chosen: the OpenCode dialog has no row \(wanted(text, preset)), not found among \(dialog.rows.count) rows.")
        }
        if let from = dialog.rows.firstIndex(where: \.cursor) {
            // 2.4+: move until the visible cursor is on the row, and wait for the terminal to redraw before Enter.
            let steps = at - from
            for _ in 0..<abs(steps) {
                try requireInFront()
                try io.sendNavigate(steps > 0 ? .down : .up)
            }
            let expectedTexts = dialog.rows.map(\.text)
            let arrived: Bool
            if steps == 0 {
                arrived = OpenCodeScreen.dialog(try readScreen()).map {
                    $0.rows.map(\.text) == expectedTexts && $0.rows.firstIndex(where: \.cursor) == at
                } ?? false
            } else {
                arrived = (try poll(timeoutMs: 1000) { lines in
                    guard let now = OpenCodeScreen.dialog(lines) else { return false }
                    return now.rows.map(\.text) == expectedTexts && now.rows.firstIndex(where: \.cursor) == at
                }) != nil
            }
            guard arrived else {
                throw failure(loc("The OpenCode dialog was not filtered to '%@'.", text), nil)
                    .logging("The OpenCode cursor is not on the row \(wanted(text, preset)) after moving (\(dialog.rows.count) rows).")
            }
            try requireInFront()
            try io.sendCommit(.enter, expect: { $0.isPicker })
            return
        }
        // Counting rows from the top is only for versions that show the cursor by colour. In the 2.4 layout a cursor that cannot be read
        // (or a screen that cannot be read) means the row under it is unknown: nothing is pressed.
        let screen = try readScreen()
        guard !OpenCodeScreen.layout24(screen),
              let now = OpenCodeScreen.dialog(screen), now.rows == dialog.rows else {
            throw failure(loc("The OpenCode dialog was not filtered to '%@'.", text), nil)
                .logging("The OpenCode cursor could not be seen in the dialog while looking for the row \(wanted(text, preset)) (\(dialog.rows.count) rows).")
        }
        if at > 0 {
            for _ in 0..<at {
                try requireInFront()
                try io.sendNavigate(.down)
            }
            // If the rows changed while moving down, the counted number of steps does not point at that row.
            guard let now = OpenCodeScreen.dialog(try readScreen()), now.rows == dialog.rows else {
                throw failure(loc("The OpenCode dialog was not filtered to '%@'.", text), nil)
                    .logging("The OpenCode dialog changed while moving down to the row \(wanted(text, preset)) (\(dialog.rows.count) rows before the move).")
            }
        }
        try requireInFront()
        try io.sendCommit(.enter, expect: { $0.isPicker })
    }

    /// How the wanted row is named in the log: the configured preset name, or only the length of a name read from the screen.
    private func wanted(_ text: String, _ preset: String?) -> String {
        preset.map { "'\($0)'" } ?? "of \(text.count) characters"
    }

    /// Types `text` in the open dialog to filter it, then picks the row equal to that text.
    private func chooseInOpenDialog(text: String, preset: String? = nil, failure: (String, String?) -> SlashCommandError) throws {
        // 2.4's variant dialog has no search field: pick from the rows as they are.
        // The dialog must be on screen before anything is typed into it.
        let screen = try readScreen()
        guard let open = OpenCodeScreen.dialog(screen) else {
            throw failure(loc("The OpenCode dialog was not filtered to '%@'.", text), nil)
                .logging("The OpenCode dialog could not be read before choosing the row \(wanted(text, preset)).")
        }
        if open.title == "Select variant", OpenCodeScreen.layout24(screen) {
            try choose(row: text, in: open, preset: preset, failure: failure)
            return
        }
        try requireInFront()
        try io.type(text)
        guard let dialog = try settled(search: text) else {
            throw failure(loc("The OpenCode dialog was not filtered to '%@'.", text), nil)
                .logging("The OpenCode dialog was not filtered to the row \(wanted(text, preset)): the rows did not settle.")
        }
        try choose(row: text, in: dialog, preset: preset, failure: failure)
    }

    /// Erases `count` characters of the search field. Sent in one go; depending on the terminal a single write takes tens of ms.
    private func erase(_ count: Int) throws {
        if count > 0 {
            try requireInFront()
            try io.type(String(repeating: Key.backspace.bytes, count: count))
        }
    }

    /// In the dialog of opencode 2 with a single provider (filtered by name only, rows have no provider column), finds out «what the provider is» from the dialog itself.
    /// Starting from the current model line (`Exo Free OpenCode Zen`), remove trailing words one at a time and filter; if a row with the `●` (current model) mark equal to the remaining text appears,
    /// the remaining text is the model name and the removed words are the provider. That the ends of the text merely happen to match is not taken as the provider
    /// (the `Free OpenCode Zen` of `Big Pickle Free OpenCode Zen` equals the end of `Exo Free OpenCode Zen` but is not a provider; PR #24 review).
    /// `typed` is the text currently in the search field. The search field is empty on return.
    private func soleProvider(current: String, typed: String, failure: (String, String?) -> SlashCommandError) throws -> [String]? {
        try erase(typed.count)
        try requireInFront()
        try io.type(current)
        guard try settled(search: current) != nil else {
            throw failure(loc("The OpenCode dialog was not filtered to '%@'.", current), nil).quoting([current])
        }
        var words = current.split(separator: " ").map(String.init)
        var provider: [String] = []
        while words.count > 1 {
            let word = words.removeLast()
            provider.insert(word, at: 0)
            try erase(word.count + 1)
            let name = words.joined(separator: " ")
            guard let dialog = try settled(search: name) else {
                throw failure(loc("The OpenCode dialog was not filtered to '%@'.", name), nil).quoting([name])
            }
            if dialog.rows.contains(where: { $0.current && OpenCodeScreen.key($0.text) == OpenCodeScreen.key(name) }) {
                try erase(name.count)
                return provider
            }
        }
        try erase(words.joined(separator: " ").count)
        return nil
    }

    private func pickModel(_ model: String, current: String?, failure: (String, String?) -> SlashCommandError) throws {
        try openDialog(command: "/models", title: "Select model", failure: failure)
        try requireInFront()
        try io.type(model)
        guard var dialog = try settled(search: model) else {
            throw failure(loc("The OpenCode dialog was not filtered to '%@'.", model), nil)
        }
        var row = model
        // Nothing is filtered: it may be a dialog with a single provider, filtered by name only. After confirming the provider, if the preset belongs to that provider, filter again by name.
        if dialog.rows.isEmpty, let current, let provider = try soleProvider(current: current, typed: model, failure: failure) {
            let words = model.split(separator: " ").map(String.init)
            let ending = words.suffix(provider.count)
            guard words.count > provider.count, zip(ending, provider).allSatisfy({ OpenCodeScreen.key($0) == OpenCodeScreen.key($1) }) else {
                throw failure(loc("Not chosen: the OpenCode dialog has no row '%@' (top row: %@).", model, loc("no rows")), nil)
            }
            row = words.dropLast(provider.count).joined(separator: " ")
            try requireInFront()
            try io.type(row)
            guard let named = try settled(search: row) else {
                throw failure(loc("The OpenCode dialog was not filtered to '%@'.", row), nil)
            }
            dialog = named
        }
        try choose(row: row, in: dialog, preset: model, failure: failure) // `row` may be the name without the provider; the log names the whole preset
        // A model with no remembered variant is followed by the variant dialog; wait until it settles (the next step handles it).
        guard (try poll(timeoutMs: 3000) { lines in
            if OpenCodeScreen.dialogTitle(lines) == "Select variant" { return true }
            return OpenCodeScreen.dialogTitle(lines) == nil && OpenCodeScreen.status(lines).map { OpenCodeScreen.key($0.model) == OpenCodeScreen.key(model) } == true
        }) != nil else {
            throw failure(loc("The OpenCode model line did not change to '%@'.", model), nil)
        }
    }

    /// False if the model has no variants and nothing could be picked.
    private func pickVariant(_ variant: String, failure: (String, String?) -> SlashCommandError) throws -> Bool {
        let screen = try readScreen()
        // If the variant dialog is already up automatically after picking the model, use it; otherwise check whether it is already that value and open it only when needed.
        if OpenCodeScreen.dialogTitle(screen) != "Select variant" {
            if OpenCodeScreen.status(screen)?.variant.map({ OpenCodeScreen.key($0) }) == OpenCodeScreen.key(variant) { return true }
            guard try openVariants(failure: failure) else { return false }
        }
        guard let dialog = OpenCodeScreen.dialog(try readScreen()) else { throw failure(loc("Could not read the OpenCode variant dialog."), nil) }
        guard let wanted = dialog.rows.first(where: { OpenCodeScreen.key($0.text) == OpenCodeScreen.key(variant) }) else {
            let rows = dialog.rows.map(\.text).joined(separator: ", ")
            throw failure(loc("This OpenCode model has no variant '%@' (%@).", variant, rows), nil).quoting([rows])
        }
        if wanted.current {
            try requireInFront()
            try io.sendCancel(.escape, expect: { $0.isPicker })
            return true
        }
        try chooseInOpenDialog(text: wanted.text, preset: variant, failure: failure)
        return true
    }

    /// If `model` is given, success only when the input box's model line is that model: rows in the dialog were picked by «counting», so the result is checked in text.
    /// `variant` likewise: the model line has to end in that variant (`Default` is shown as no variant).
    private func finish(before: DefaultsSnapshot?, model: String?, variant: String?, failure: (String, String?) -> SlashCommandError) throws -> Outcome {
        func holds(_ status: (model: String, variant: String?)) -> Bool {
            if let model, OpenCodeScreen.key(status.model) != OpenCodeScreen.key(model) { return false }
            if let variant, OpenCodeScreen.key(status.variant ?? "Default") != OpenCodeScreen.key(variant) { return false }
            return true
        }
        // Name what did not hold: the model if that is wrong, else model and variant. The log gets neither (the variant may be a row read from the screen).
        func expected(_ status: (model: String, variant: String?)?) -> String {
            if let model, status.map({ OpenCodeScreen.key($0.model) != OpenCodeScreen.key(model) }) ?? true { return model }
            return [model, variant].compactMap { $0 }.joined(separator: " · ")
        }
        let logged = "The OpenCode model line did not show the \(model == nil ? "variant" : "model and variant") chosen."
        guard let lines = try poll(timeoutMs: 4000, { OpenCodeScreen.idle($0) && OpenCodeScreen.status($0).map(holds) == true })
                ?? (try poll(timeoutMs: 0, { OpenCodeScreen.idle($0) })),
              let status = OpenCodeScreen.status(lines) else {
            throw failure(loc("Stopped: the OpenCode input box did not come back."), nil)
        }
        guard holds(status) else {
            throw failure(loc("The OpenCode model line did not change to '%@'.", expected(status)), nil).logging(logged)
        }
        var warning: String?
        if let before {
            if case .failed(let reason) = defaults.restore(to: before, layout24: seen.layout24) { warning = loc("Could not put back the default for new sessions: %@", reason) }
            sleep(250)
            if case .failed(let reason) = defaults.restore(to: before, layout24: seen.layout24) { warning = loc("Could not put back the default for new sessions: %@", reason) }
            // OpenCode applies a change to its file to running sessions: the switch counts only if the session still shows it after the restore.
            sleep(300)
            let after = io.freshSnapshot().flatMap({ OpenCodeScreen.status($0.lines) })
            guard let after, holds(after) else {
                // The switch had finished: no keys now (a dialog on screen may be the user's).
                throw SlashCommandError(loc("The OpenCode model line did not change to '%@'.", expected(after)), reason: .agentUIChanged).logging(logged + " It went back after the default was put back.")
            }
        }
        return Outcome(confirmations: ["Using \(status.model)" + (status.variant.map { " · \($0)" } ?? "")], warning: warning)
    }
}
