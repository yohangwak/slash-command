import Foundation

// Switches model and effort with grok (xAI's Grok Build CLI, 1.0.46 and 1.0.50).
//
// Measured 2026-10-07 (in a separately opened test terminal):
// - A single line `/model <model> [window] [effort]` changes this session's model and effort, and the label on the bottom border of the input box
//   changes to `Grok 4.7 (xhigh)`. For a nonexistent model, a line «Unknown model: …» appears.
// - 🔴 Both the `/model` command and the picker (opened by typing only `/model`: 3 steps, model → window size → effort) save the «new session default»
//   to `[models] default · default_reasoning_effort` in `~/.grok/config.toml`. There is no "this session only" confirmation.
//   So, like claude's command mode, «after switching, restore only those two keys to their pre-switch values» (other keys and writes by other sessions are left alone).
// - If there is text being written in the input box it would mix with the command, so send only when it is empty.
//
// Measured 2026-10-12 on a test Mac (1.0.50, in a separately opened test session):
// - A just-opened session (first screen) has only the release channel marker `[stable]` in the hint line's place (`Grok Build  1.0.50 [stable]` when the window is short).
//   After doing anything, it becomes the old hint line.
// - When the permission mode is not the default it follows the label: `Grok 4.7 (high) · always-approve`, `· plan`, `· auto-review`.
// - If the window is taller than 20 lines there is one blank line between the bottom border and the hint line. At 20 lines or fewer the hint line is always just `Ctrl+x:shortcuts`.
//
// Measured 2026-12-03 (Grok Build 2.0.9 `[unified]`, in a separately opened test session):
// - The release channel marker stays at the right end of the hint line: `Shift+Tab:mode  │  Ctrl+x:shortcuts        [unified]`.
// - `/model <model> [window] [effort]` still switches, but for a model with a Fast option a second picker (`❯ Standard` / `Fast`) follows Enter,
//   with the cursor always on Standard. The session's current speed shows in the label: `Grok 4.7 (medium) · Fast · always-approve`.
//   The app picks the row that keeps the session's current speed. Then `Switched to Grok 4.7 (xhigh effort, Standard)`.
// - The model list moved to `~/.grok/agent-host/models_cache.json` (Cursor's model catalog: `name`, `clientDisplayName`, `parameterDefinitions`).
//   The effort parameter is called `reasoning_effort`, `effort` or `reasoning` depending on the model.
// - The two keys in `[models]` are the same; the model is written with its speed: `default = "grok-4.7[fast=false]"`.
// - A model without effort given an effort answers `current model does not support reasoning effort` and changes nothing.

/// Reads the grok input box from the screen. Reads from the bottom line up — similar text in the conversation is ignored.
public enum GrokScreen {
    public struct Box: Equatable, Sendable {
        /// The text after `│ ❯ ` (joined if multiple lines). "" if empty.
        public let input: String
        /// The model part from the label on the bottom border (`Grok 4.7 (xhigh)`). nil if none.
        public let label: String?
        public let footer: String
        /// The label says the session runs in Fast mode (`Grok 4.7 (medium) · Fast · always-approve`, 2.0).
        public var fast: Bool = false
    }

    static let placeholders: Set<String> = ["Build anything"]

    /// Shortcut hints shown at the bottom of Grok's input box (1.x–2.0.9 used `Ctrl+x:shortcuts`; 2.0.15 uses `Ctrl+.:shortcuts`).
    static let shortcutHints = ["Ctrl+x:shortcuts", "Ctrl+.:shortcuts"]

    static func hasShortcutHint(_ footer: String) -> Bool {
        shortcutHints.contains { footer.contains($0) }
    }

    /// The hint-line slot of a just-opened session:
    /// - 1.x–2.0.15: `[stable]`, `Grok Build  1.0.50 [stable]`
    /// - 2.0.25: `<dir> ▾  Local ▾  [unified]`, `<dir> ▾  Local ▾  Grok Build  2.0.25 [unified]`
    static func isChannelTag(_ footer: String) -> Bool {
        if footer.range(of: "^(Grok Build +[0-9][^ ]* +)?\\[[a-z0-9-]+\\]$", options: .regularExpression) != nil {
            return true
        }
        guard footer.contains("▾"),
              footer.range(of: #"\[[a-z0-9-]+\]$"#, options: .regularExpression) != nil,
              !footer.localizedCaseInsensitiveContains("Ctrl+c:cancel"),
              !footer.contains("Enter:") else { return false }
        return true
    }

    /// The input box at the very bottom of the screen: the last line is the hint line, above it the bottom border (`╰…╯`), above that the input lines starting with `│`, above that the top border (`╭`).
    public static func box(_ screen: [String]) -> Box? {
        var lines = screen.map { $0.trimmingCharacters(in: .whitespaces) }
        while lines.last?.isEmpty == true { lines.removeLast() }
        guard lines.count >= 3, let footer = lines.last, hasShortcutHint(footer) || isChannelTag(footer) else { return nil }
        lines.removeLast()
        while lines.last?.isEmpty == true { lines.removeLast() }
        guard lines.count >= 2, let bottom = lines.last, bottom.hasPrefix("╰"), bottom.hasSuffix("╯") else { return nil }
        var rows: [String] = []
        var index = lines.count - 2
        while index >= 0, lines[index].hasPrefix("│") {
            rows.insert(lines[index], at: 0)
            index -= 1
        }
        guard index >= 0, lines[index].hasPrefix("╭"), !rows.isEmpty else { return nil }
        var text = ""
        for (offset, row) in rows.enumerated() {
            var body = row
            if body.hasPrefix("│") { body.removeFirst() }
            if body.hasSuffix("│") { body.removeLast() }
            body = body.trimmingCharacters(in: .whitespaces)
            if offset == 0 {
                guard body.hasPrefix("❯") else { return nil }
                body = String(body.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            text += (text.isEmpty ? "" : "\n") + body
        }
        return Box(input: text, label: label(inBorder: bottom), footer: footer, fast: fast(inBorder: bottom))
    }

    static func fast(inBorder border: String) -> Bool {
        let parts = border.split(separator: "─", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let whole = parts.last(where: { !$0.isEmpty && $0 != "╯" && $0 != "╰" }) else { return false }
        return whole.components(separatedBy: " · ").dropFirst().contains { $0.trimmingCharacters(in: .whitespaces) == "Fast" }
    }

    /// The hint line without the release channel marker that 2.0 keeps at its right end (`… Ctrl+x:shortcuts   [unified]`).
    static func hint(_ footer: String) -> String {
        let words = footer.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        guard words.count > 1, let last = words.last, last.range(of: "^\\[[a-z0-9-]+\\]$", options: .regularExpression) != nil else {
            return words.joined(separator: " ")
        }
        return words.dropLast().joined(separator: " ")
    }

    /// The speed picker 2.0 shows after `/model …` for a model with a Fast option: the two rows `❯ Standard` and `Fast` above the input box.
    /// Returns the row the cursor is on, or nil when that picker is not showing.
    /// Whether a list is drawn directly above the input box: the speed picker ends in a `──` rule right above `╭`, also when a low window
    /// cuts off its rows. An idle box has a blank line or the conversation there. Nothing is erased from the box while a list holds the keys.
    static func listAboveBox(_ screen: [String]) -> Bool {
        let trimmed = screen.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let top = trimmed.lastIndex(where: { $0.hasPrefix("╭") && $0.hasSuffix("╮") }), top >= 1 else { return false }
        return trimmed[top - 1].hasPrefix("──")
    }

    public static func speedPicker(_ screen: [String]) -> (cursor: String, rows: [String])? {
        // The speed the model already runs at is marked `(active)` when the model stays the same: `❯ Standard (active)`.
        func row(_ line: String) -> (name: String, cursor: Bool) {
            var text = line.trimmingCharacters(in: .whitespaces)
            let cursor = text.hasPrefix("❯ ")
            if cursor { text = String(text.dropFirst(2)) }
            if text.hasSuffix(" (active)") { text = String(text.dropLast(" (active)".count)) }
            return (text, cursor)
        }
        // Only above an input box that holds the command (the picker belongs to it), and only the two rows between the rules
        // directly above that box: `Standard` and `Fast` in the conversation are never read.
        guard let box = box(screen), box.input.hasPrefix("/model") else { return nil }
        let trimmed = screen.map { $0.trimmingCharacters(in: .whitespaces) }
        func rule(_ index: Int) -> Bool { index >= 0 && trimmed[index].hasPrefix("──") }
        // The rule above the rows may be cut off at the top of a low window; then the rows are the first lines on screen.
        guard let top = trimmed.lastIndex(where: { $0.hasPrefix("╭") && $0.hasSuffix("╮") }), top >= 3,
              rule(top - 1), top == 3 || rule(top - 4) else { return nil }
        let rows = [row(screen[top - 3]), row(screen[top - 2])]
        guard rows[0].name == "Standard", rows[1].name == "Fast" else { return nil }
        let marked = rows.filter(\.cursor)
        guard marked.count == 1 else { return nil }
        return (marked[0].name, ["Standard", "Fast"])
    }

    /// The label from `╰───── Grok 4.7 (xhigh) ─╯`. The trailing permission mode (` · always-approve`) is stripped.
    static func label(inBorder border: String) -> String? {
        var inner = border
        inner.removeFirst()
        inner.removeLast()
        let parts = inner.split(separator: "─", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let whole = parts.last(where: { !$0.isEmpty }) else { return nil }
        let model = whole.components(separatedBy: " · ")[0].trimmingCharacters(in: .whitespaces)
        return model.isEmpty ? nil : model
    }

    /// While working there is a status line above the input box: `⠹ Waiting for response… 1.4s   1.4s ⇣38.7k [stop]` (starts with a spinner and ends with `[stop]`).
    public static func working(_ screen: [String]) -> Bool {
        screen.contains { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            guard let first = text.unicodeScalars.first, (0x2800...0x28FF).contains(first.value) else { return false }
            return text.hasSuffix("[stop]")
        }
    }

    /// The idle state where the input box is «empty» and nothing is open. Accepted only when the hint line is a known form (input field / conversation focused / release channel marker of a just-opened session /
    /// the short hint line of a short window) — while working `Ctrl+c:cancel` is added to the hint line (measured 2026-10-07: the input box still looks empty),
    /// and with a picker, command list, or text being written `Enter:send …` is added. A hint line never seen before is not idle.
    /// When the window is 20 lines or fewer the hint line is always just `Ctrl+x:shortcuts` (measured on 1.0.50: even while working, even with a picker open), so working is screened out by the status line —
    /// a picker or text being written is caught because the input box has text.
    public static func idle(_ screen: [String]) -> Bool {
        guard let box = box(screen), !working(screen), !listAboveBox(screen) else { return false }
        let footer = hint(box.footer)
        let known = shortcutHints.contains { footer == "Shift+Tab:mode │ \($0)" || footer == $0 }
            || (footer.hasPrefix("Space:prompt") && !footer.contains("cancel")) || isChannelTag(box.footer.trimmingCharacters(in: .whitespaces))
        return known && (box.input.isEmpty || placeholders.contains(box.input))
    }

    /// Orca (1.4.287, measured 2026-12-03) gives the text of Grok's input box separately as `draft` and leaves only `❯` of that row on the
    /// screen, borders included. Puts the draft back into the row so the box reads as it does in other terminals. Lines without a
    /// bare `❯` row between the box borders are returned unchanged; a nil draft (other terminals) changes nothing.
    public static func lines(_ screen: [String], draft: String?) -> [String] {
        guard let draft else { return screen }
        let trimmed = screen.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let row = trimmed.lastIndex(of: "❯"), row >= 1, row + 1 < screen.count,
              trimmed[row - 1].hasPrefix("╭"), trimmed[row + 1].hasPrefix("╰") else { return screen }
        let parts = draft.components(separatedBy: "\n")
        let rows = parts.enumerated().map { index, text in "  │ " + (index == 0 ? "❯ " : "") + text + " │" }
        var result = screen
        result.replaceSubrange(row...row, with: rows)
        return result
    }

    /// The text of the input box (placeholder text counts as empty). nil if the box cannot be read.
    public static func draft(_ screen: [String]) -> String? {
        guard let box = box(screen) else { return nil }
        return placeholders.contains(box.input) ? "" : box.input
    }

    /// Label `Grok 4.7 (xhigh)` → (name, effort). effort is nil for a model without effort.
    public static func parse(label: String) -> (name: String, effort: String?) {
        guard label.hasSuffix(")"), let open = label.lastIndex(of: "(") else { return (label, nil) }
        let effort = String(label[label.index(after: open)..<label.index(before: label.endIndex)])
        let name = String(label[..<open]).trimmingCharacters(in: .whitespaces)
        return (name, effort)
    }

    /// Normalizes a model name or id for comparison (`grok-4.6` and `Grok 4.6` become `grok46`).
    static func key(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// Lines in the last few lines where grok answers in the «unknown» vein. Lines from earlier attempts may remain on screen, so the caller compares «before and after» and looks only at new lines.
    public static func errorLines(_ screen: [String], bottom: Int = 14) -> [String] {
        let tail = screen.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(bottom)
        return tail.map { $0.trimmingCharacters(in: .whitespaces) }.filter { line in
            // Only grok's own refusal lines: a conversation line that merely says "not available" is not one, and a missed refusal
            // ends in the timeout below instead (nothing more is sent).
            ["Unknown model", "Invalid model", "Invalid effort", "current model does not support"].contains { line.hasPrefix($0) }
        }
    }
}

/// `~/.grok/models_cache.json` — the model list grok has fetched from the server.
public struct GrokModels: Sendable {
    public struct Model: Equatable, Sendable {
        public let id: String
        public let name: String
        /// Supported efforts (from the lowest level). Empty for a model without effort.
        public let efforts: [String]
    }

    public let models: [Model]

    static let rank = ["minimal", "low", "medium", "high", "xhigh", "max"]

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok/models_cache.json")
    }

    /// Grok Build 2.0 keeps the list here, in the shape of Cursor's model catalog.
    public static var unifiedURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok/agent-host/models_cache.json")
    }

    /// The 2.0 list when it is there, otherwise the 1.x list.
    public static func load() -> GrokModels {
        if let data = try? Data(contentsOf: unifiedURL) {
            let models = parseUnified(data)
            if !models.models.isEmpty { return models }
        }
        return load(from: defaultURL)
    }

    public static func load(from url: URL) -> GrokModels {
        guard let data = try? Data(contentsOf: url) else { return GrokModels(models: []) }
        let unified = parseUnified(data)
        return unified.models.isEmpty ? parse(data) : unified
    }

    /// 2.0: `{"models": {"0001": {"name": "grok-4.7", "clientDisplayName": "Grok 4.7", "parameterDefinitions": [{"id": "reasoning_effort", "parameterType": {"enumParameter": {"values": [{"value": "low"}, …]}}}]}}}`.
    static func parseUnified(_ data: Data) -> GrokModels {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let table = root["models"] as? [String: Any] else { return GrokModels(models: []) }
        var found: [Model] = []
        for (_, value) in table {
            guard let info = value as? [String: Any], let id = info["name"] as? String,
                  let name = info["clientDisplayName"] as? String else { continue }
            let parameters = info["parameterDefinitions"] as? [[String: Any]] ?? []
            let effortParameter = parameters.first { ["reasoning_effort", "effort", "reasoning"].contains($0["id"] as? String ?? "") }
            let type = effortParameter?["parameterType"] as? [String: Any]
            let values = ((type?["enumParameter"] as? [String: Any])?["values"] as? [[String: Any]] ?? []).compactMap { $0["value"] as? String }
            let efforts = values.sorted { (rank.firstIndex(of: $0) ?? 99) < (rank.firstIndex(of: $1) ?? 99) }
            found.append(Model(id: id, name: name, efforts: efforts))
        }
        return GrokModels(models: found.sorted { $0.id < $1.id })
    }

    static func parse(_ data: Data) -> GrokModels {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let table = root["models"] as? [String: Any] else { return GrokModels(models: []) }
        var found: [Model] = []
        for (_, value) in table {
            guard let info = (value as? [String: Any])?["info"] as? [String: Any],
                  let id = info["id"] as? String, info["hidden"] as? Bool != true else { continue }
            let name = info["name"] as? String ?? id
            let supports = info["supports_reasoning_effort"] as? Bool ?? false
            let listed = (info["reasoning_efforts"] as? [[String: Any]] ?? []).compactMap { $0["value"] as? String }
            let efforts = supports ? listed.sorted { (rank.firstIndex(of: $0) ?? 99) < (rank.firstIndex(of: $1) ?? 99) } : []
            found.append(Model(id: id, name: name, efforts: efforts))
        }
        return GrokModels(models: found.sorted { $0.id < $1.id })
    }

    /// The model matching the preset's model field (an id or screen name). nil if the list is empty (not knowing differs from not having).
    public func resolve(_ text: String) -> Model? {
        let wanted = text.trimmingCharacters(in: .whitespaces).lowercased()
        return models.first { $0.id.lowercased() == wanted || $0.name.lowercased() == wanted }
    }

    public func model(named name: String) -> Model? {
        models.first { $0.name.lowercased() == name.lowercased() }
    }
}

/// Handles only the two keys `default` and `default_reasoning_effort` in `[models]` of `~/.grok/config.toml`.
public struct GrokDefaults: Sendable {
    public let url: URL

    public init(url: URL = GrokDefaults.defaultURL) {
        self.url = url
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok/config.toml")
    }

    static let keys = ["default", "default_reasoning_effort"]

    public func snapshot() -> DefaultsSnapshot { DefaultsFile.snapshot(url) }

    public enum Outcome: Equatable, Sendable {
        case unchanged
        case restored
        case failed(String)
    }

    /// Restores only the two keys in the current file to their pre-switch values. Everything else (other keys, what other sessions wrote) is left alone.
    /// If the file did not exist before the switch, it removes the two keys, and removes the file too if nothing is left.
    public func restore(to snapshot: DefaultsSnapshot) -> Outcome {
        let before: String
        var wasAbsent = false
        switch snapshot {
        case .unreadable(let reason): return .failed(loc("Could not read the Grok settings file before switching: %@", reason))
        case .absent: before = ""; wasAbsent = true
        case .content(let data):
            guard let text = String(data: data, encoding: .utf8) else { return .failed(loc("The Grok settings file as it was before switching is not UTF-8")) }
            before = text
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            if wasAbsent { return .unchanged }
            do { try DefaultsFile.write(Data(before.utf8), to: url); return .restored } catch { return .failed(error.localizedDescription) }
        }
        guard let current = (try? Data(contentsOf: url)).flatMap({ String(data: $0, encoding: .utf8) }) else {
            return .failed(loc("Could not read the Grok settings file"))
        }
        guard let fixed = GrokDefaults.restoring(current: current, from: before) else {
            return .failed(loc("The Grok settings file is in a form the app does not edit"))
        }
        if fixed == current { return .unchanged }
        do {
            if wasAbsent, fixed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try FileManager.default.removeItem(at: url.resolvingSymlinksInPath())
            } else {
                try DefaultsFile.write(Data(fixed.utf8), to: url)
            }
            return .restored
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    public func restore(to before: String) -> Outcome { restore(to: .content(Data(before.utf8))) }

    // MARK: Text handling
    //
    // Not a full TOML parser. The file is split into statements (a table header, a `key = value` that may span lines,
    // or a comment/blank line) so that a `[` or `default =` inside a multi-line string or array is never taken for a
    // header or a key. Only the two keys written directly under the `[models]` header are touched. A file whose
    // statements cannot be told apart, or that sets those keys any other way, is refused (`nil`) instead of guessed at.

    /// One physical line, without its `\r` (kept as a flag so the file is written back byte for byte).
    struct Line: Equatable {
        var text: String
        var cr: Bool
    }

    enum Statement: Equatable {
        /// A blank or comment-only line.
        case trivia(line: Int)
        /// `[a.b]` (or `[[a.b]]` when `array`).
        case header(path: [String], array: Bool, line: Int)
        /// `a.b = value`, spanning `lines` (more than one for a multi-line string, array or inline table).
        case pair(key: [String], lines: ClosedRange<Int>)

        var lines: ClosedRange<Int> {
            switch self {
            case .trivia(let line), .header(_, _, let line): return line...line
            case .pair(_, let lines): return lines
            }
        }
    }

    struct Document {
        var lines: [Line]
        var statements: [Statement]
    }

    /// Split on the `\n` scalar itself. Not `components(separatedBy: "\n")`: Windows' Foundation compares characters there,
    /// and `\r\n` is one character, so a CRLF file came back as one line (PR #83, Windows CI).
    static func lines(of text: String) -> [Line] {
        var result: [Line] = []
        var current = String.UnicodeScalarView()
        func finish() {
            let cr = current.last == "\r"
            if cr { current.removeLast() }
            result.append(Line(text: String(current), cr: cr))
            current = String.UnicodeScalarView()
        }
        for scalar in text.unicodeScalars {
            if scalar == "\n" { finish() } else { current.append(scalar) }
        }
        finish()
        return result
    }

    /// Why the file's text cannot be restored safely, checked before anything is sent (nil when it can).
    static func unsupportedReason(_ data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8) else { return loc("The Grok settings file as it was before switching is not UTF-8") }
        guard let document = parse(text), modelsTable(document) != .unsupported else {
            return loc("The Grok settings file is in a form the app does not edit")
        }
        return nil
    }

    static func joined(_ lines: [Line]) -> String {
        lines.map { $0.text + ($0.cr ? "\r" : "") }.joined(separator: "\n")
    }

    /// Splits the text into statements, or `nil` when it cannot (an unterminated string, array or header, or a key it cannot read).
    static func parse(_ text: String) -> Document? {
        let lines = lines(of: text)
        let scalars = lines.enumerated().map { index, line -> [Unicode.Scalar] in
            var chars = Array(line.text.unicodeScalars)
            if index == 0, chars.first == "\u{FEFF}" { chars.removeFirst() }
            return chars
        }
        var statements: [Statement] = []
        var index = 0
        while index < scalars.count {
            let chars = scalars[index]
            var col = skipSpace(chars, 0)
            if col == chars.count || chars[col] == "#" {
                statements.append(.trivia(line: index))
                index += 1
                continue
            }
            if chars[col] == "[" {
                let array = col + 1 < chars.count && chars[col + 1] == "["
                col += array ? 2 : 1
                guard let (path, after) = key(chars, col) else { return nil }
                col = after
                for _ in 0..<(array ? 2 : 1) {
                    guard col < chars.count, chars[col] == "]" else { return nil }
                    col += 1
                }
                col = skipSpace(chars, col)
                guard col == chars.count || chars[col] == "#" else { return nil }
                statements.append(.header(path: path, array: array, line: index))
                index += 1
                continue
            }
            guard let (path, after) = key(chars, col), after < chars.count, chars[after] == "=",
                  let end = valueEnd(scalars, line: index, col: after + 1) else { return nil }
            statements.append(.pair(key: path, lines: index...end))
            index = end + 1
        }
        return Document(lines: lines, statements: statements)
    }

    private static func skipSpace(_ chars: [Unicode.Scalar], _ start: Int) -> Int {
        var col = start
        while col < chars.count, chars[col] == " " || chars[col] == "\t" { col += 1 }
        return col
    }

    /// A dotted key (bare, `"basic"` or `'literal'` parts) starting at `start`; returns the parts and the column after the trailing spaces.
    private static func key(_ chars: [Unicode.Scalar], _ start: Int) -> ([String], Int)? {
        var parts: [String] = []
        var col = skipSpace(chars, start)
        while true {
            guard col < chars.count else { return nil }
            var part = ""
            switch chars[col] {
            case "\"", "'":
                let quote = chars[col]
                col += 1
                var closed = false
                while col < chars.count {
                    let char = chars[col]
                    if char == quote { closed = true; col += 1; break }
                    // A key spelled with an escape could be one of the two keys in disguise; such a file is not handled.
                    if quote == "\"", char == "\\" { return nil }
                    part.unicodeScalars.append(char)
                    col += 1
                }
                guard closed else { return nil }
            default:
                while col < chars.count, isBare(chars[col]) {
                    part.unicodeScalars.append(chars[col])
                    col += 1
                }
                guard !part.isEmpty else { return nil }
            }
            parts.append(part)
            col = skipSpace(chars, col)
            guard col < chars.count, chars[col] == "." else { return (parts, col) }
            col = skipSpace(chars, col + 1)
        }
    }

    private static func isBare(_ char: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(char) || ("A"..."Z").contains(char) || ("0"..."9").contains(char) || char == "_" || char == "-"
    }

    /// The line on which the value that starts at (`line`, `col`) ends, or `nil` when it never ends.
    /// Follows strings (with their escapes), multi-line strings, comments, and nested arrays and inline tables.
    private static func valueEnd(_ lines: [[Unicode.Scalar]], line start: Int, col startCol: Int) -> Int? {
        var line = start
        var col = startCol
        var depth = 0
        var sawValue = false
        while true {
            let chars = lines[line]
            if col >= chars.count {
                if depth == 0 { return sawValue ? line : nil }
                line += 1
                col = 0
                guard line < lines.count else { return nil }
                continue
            }
            let char = chars[col]
            switch char {
            case " ", "\t":
                col += 1
            case "#":
                col = chars.count
            case "[", "{":
                depth += 1
                sawValue = true
                col += 1
            case "]", "}":
                depth -= 1
                guard depth >= 0 else { return nil }
                col += 1
            case "\"", "'":
                sawValue = true
                let triple = col + 2 < chars.count && chars[col + 1] == char && chars[col + 2] == char
                if triple {
                    guard let (endLine, endCol) = multiLineStringEnd(lines, line: line, col: col + 3, quote: char) else { return nil }
                    line = endLine
                    col = endCol
                } else {
                    col += 1
                    var closed = false
                    while col < chars.count {
                        if chars[col] == char { closed = true; col += 1; break }
                        if char == "\"", chars[col] == "\\" { col += 1 }
                        col += 1
                    }
                    guard closed else { return nil }
                }
            default:
                sawValue = true
                col += 1
            }
        }
    }

    /// The position after the closing `"""` / `'''` of a multi-line string whose content starts at (`line`, `col`).
    /// A closing delimiter may be preceded by one or two quotes that belong to the content (`""""` and `"""""`).
    private static func multiLineStringEnd(_ lines: [[Unicode.Scalar]], line start: Int, col startCol: Int, quote: Unicode.Scalar) -> (Int, Int)? {
        var line = start
        var col = startCol
        while line < lines.count {
            let chars = lines[line]
            while col < chars.count {
                if quote == "\"", chars[col] == "\\" {
                    col += 2 // An escape; a backslash at the end of the line continues the string on the next line.
                    continue
                }
                if chars[col] == quote {
                    var run = 0
                    while col + run < chars.count, chars[col + run] == quote { run += 1 }
                    if run >= 3 {
                        guard run <= 5 else { return nil }
                        return (line, col + run)
                    }
                    col += run
                    continue
                }
                col += 1
            }
            line += 1
            col = 0
        }
        return nil
    }

    enum ModelsTable: Equatable {
        /// The two keys are set some other way (a dotted key, an inline table, `[models.default]`, `[[models]]`, or a
        /// second `[models]` header), so rewriting only the `[models]` table would not restore them.
        case unsupported
        case absent
        /// The `[models]` header statement and the statements up to the next header.
        case found(header: Int, body: Range<Int>)
    }

    static func modelsTable(_ document: Document) -> ModelsTable {
        let targets = keys.map { ["models", $0] }
        func touchesTargets(_ path: [String]) -> Bool {
            path == ["models"] || targets.contains { path.starts(with: $0) }
        }
        var table: [String] = []
        var headerIndex: Int?
        var bodyEnd = document.statements.count
        for (index, statement) in document.statements.enumerated() {
            switch statement {
            case .trivia:
                continue
            case .header(let path, let array, _):
                if headerIndex != nil, bodyEnd == document.statements.count { bodyEnd = index }
                table = path
                if path == ["models"], !array {
                    guard headerIndex == nil else { return .unsupported }
                    headerIndex = index
                    bodyEnd = document.statements.count
                } else if touchesTargets(path) {
                    return .unsupported
                }
            case .pair(let key, _):
                let full = table + key
                guard touchesTargets(full) else { continue }
                // The only form handled: `default = …` or `default_reasoning_effort = …` directly under `[models]`.
                let direct = table == ["models"] && headerIndex != nil && key.count == 1 && keys.contains(key[0])
                guard direct else { return .unsupported }
            }
        }
        guard let headerIndex else { return .absent }
        return .found(header: headerIndex, body: (headerIndex + 1)..<bodyEnd)
    }

    private static func isTarget(_ statement: Statement) -> Bool {
        if case .pair(let key, _) = statement, key.count == 1, keys.contains(key[0]) { return true }
        return false
    }

    /// The text of `current` with the two keys of `[models]` put back as they were in `before`, everything else kept byte for byte.
    /// `nil` when either text cannot be handled safely (see `parse` and `modelsTable`); the caller then writes nothing.
    static func restoring(current: String, from before: String) -> String? {
        guard let now = parse(current), let then = parse(before) else { return nil }
        let thenBody: Range<Int>?
        switch modelsTable(then) {
        case .unsupported: return nil
        case .absent: thenBody = nil
        case .found(_, let body): thenBody = body
        }
        let header: Int, body: Range<Int>
        switch modelsTable(now) {
        case .unsupported: return nil
        case .absent: return current
        case .found(let foundHeader, let foundBody): (header, body) = (foundHeader, foundBody)
        }
        var lines = now.lines
        let headerLine = now.statements[header].lines.lowerBound
        let end = body.upperBound < now.statements.count ? now.statements[body.upperBound].lines.lowerBound : lines.count
        let range = headerLine..<end
        var kept: [Line] = []
        for statement in now.statements[body] where !isTarget(statement) {
            kept.append(contentsOf: statement.lines.map { lines[$0] })
        }
        // Lines put back use this file's line ending (the header's, or any line's when the header is the last line), whatever the file had before.
        let crlf = headerLine + 1 < lines.count ? lines[headerLine].cr : lines.contains(where: \.cr)
        var restored: [Line] = []
        if let thenBody {
            for key in keys {
                guard let statement = then.statements[thenBody].first(where: {
                    if case .pair(let path, _) = $0 { return path == [key] }
                    return false
                }) else { continue }
                restored.append(contentsOf: statement.lines.map { Line(text: then.lines[$0].text, cr: crlf) })
            }
        }
        // A blank line at the end of the table goes after the table, not after the key.
        var trailing: [Line] = []
        while let last = kept.last, last.text.trimmingCharacters(in: .whitespaces).isEmpty {
            trailing.insert(kept.removeLast(), at: 0)
        }
        // The table ends a file that has no final newline (Grok can write its keys that way).
        let endsUnterminated = trailing.isEmpty && end == now.lines.count
        if endsUnterminated, !restored.isEmpty {
            // The line that was last now has a line after it, so it gets the file's line ending.
            if kept.isEmpty { lines[headerLine].cr = crlf } else { kept[kept.count - 1].cr = crlf }
        }
        let table = kept + restored
        var replacement = [lines[headerLine]] + table
        if table.isEmpty && thenBody == nil {
            // The `[models]` table did not originally exist and is now empty — remove the table header together with one blank line before it.
            replacement = []
            if headerLine > 0, lines[headerLine - 1].text.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.replaceSubrange((headerLine - 1)..<range.upperBound, with: trailing)
                return joined(endingLike: before, endsUnterminated: endsUnterminated, lines, crlf: crlf)
            }
        }
        lines.replaceSubrange(range, with: replacement + trailing)
        return joined(endingLike: before, endsUnterminated: endsUnterminated, lines, crlf: crlf)
    }

    /// When the table ran to the end of a file without a final newline, whatever line is now last may carry the `\r` of a
    /// line ending whose `\n` went with a removed line, or a put-back line may be last. The file then ends as it did before
    /// the switch: with one line ending if `before` had a final newline, with none (and no lone `\r`) if it did not.
    private static func joined(endingLike before: String, endsUnterminated: Bool, _ lines: [Line], crlf: Bool) -> String {
        var lines = lines
        if endsUnterminated, !lines.isEmpty {
            // Scalars, not `hasSuffix("\n")`: Swift reads `\r\n` as one character, which is not "\n".
            let newline = before.unicodeScalars.last == "\n"
            lines[lines.count - 1].cr = newline ? crlf : false
            if newline { lines.append(Line(text: "", cr: false)) }
        }
        return joined(lines)
    }
}

/// Changes this session's model and effort with grok's `/model` command.
public struct GrokDriver {
    public let io: TerminalIO
    public let sleep: (Int) -> Void
    public let models: GrokModels
    public let defaults: GrokDefaults
    public let keepDefaults: Bool
    public let stillInFront: () -> Bool

    public init(io: TerminalIO, sleep: @escaping (Int) -> Void, models: GrokModels = GrokModels.load(),
                defaults: GrokDefaults = GrokDefaults(), keepDefaults: Bool,
                stillInFront: @escaping () -> Bool = { true }) {
        self.io = io
        self.sleep = sleep
        self.models = models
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

    // MARK: Waiting for the screen

    /// The screen with Orca's separately given draft put back into the input box (`GrokScreen.lines(_:draft:)`).
    private func read() -> [String]? {
        io.freshSnapshot().map { GrokScreen.lines($0.lines, draft: $0.draft) }
    }

    private func poll(timeoutMs: Int, _ condition: ([String]) -> Bool) throws -> [String]? {
        let started = DispatchTime.now()
        var simulated = 0
        while true {
            guard let lines = read() else {
                if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
                throw SlashCommandError(loc("Stopped: could not read the Grok terminal screen."), reason: .screenUnreadable)
            }
            if condition(lines) { return lines }
            let real = Int((DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000)
            if max(real, simulated) >= timeoutMs { return nil }
            sleep(Runner.pollMs)
            simulated += Runner.pollMs
        }
    }

    /// If the text we wrote remains in the input box, erase it (other text is left alone).
    private func clear(_ text: String) {
        guard io.lastFailure == nil, stillInFront() else { return }
        // Only an input box that is being edited: while the speed picker (or anything else) is drawn above it, Backspace would go there.
        guard let lines = read(), GrokScreen.speedPicker(lines) == nil, !GrokScreen.listAboveBox(lines),
              let now = GrokScreen.draft(lines), !now.isEmpty, text.hasPrefix(now) || now.hasPrefix(text) else { return }
        for _ in 0..<(now.count + 2) {
            guard stillInFront() else { return }
            try? io.press(.backspace)
            guard let lines = read() else { return }
            if GrokScreen.draft(lines)?.isEmpty == true { return }
        }
    }

    // MARK: Switching

    public func apply(_ preset: AgentPreset) throws -> Outcome { try guarded { try applyUnguarded(preset, before: $0) } }

    /// Leaves the model alone and raises or lowers only the effort by one step.
    public func stepEffort(up: Bool) throws -> Outcome { try guarded { try stepEffortUnguarded(up: up, before: $0) } }

    /// At whatever step it was thrown — including when the screen could not be read after confirming — restore the new-session default to its pre-switch value, then report the failure.
    private func guarded(_ body: (DefaultsSnapshot?) throws -> Outcome) throws -> Outcome {
        let before = keepDefaults ? defaults.snapshot() : nil
        // If the pre-switch values could not be read, it cannot restore — stop before sending anything. (A file that "did not exist" is fine: it is removed again at the end.)
        try DefaultsFile.refuseIfUnreadable(before, name: "grok")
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

    /// Starts only in the idle state with an empty input box. On failure it erases only the text we wrote and stops.
    private func applyUnguarded(_ preset: AgentPreset, before: DefaultsSnapshot?) throws -> Outcome {
        guard let first = read() else {
            if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
            throw SlashCommandError(loc("Not switched: could not read the Grok terminal screen."), reason: .screenUnreadable)
        }
        guard GrokScreen.box(first) != nil else {
            throw SlashCommandError(loc("Not switched: the Grok input box is not visible. If a picker or a confirmation is showing, deal with that first."), reason: .agentNotReady)
        }
        if let draft = GrokScreen.draft(first), !draft.isEmpty {
            throw SlashCommandError(loc("Not switched: there is text in the Grok input box. Send or clear it, then press again."), reason: .draftBlocks)
        }
        guard GrokScreen.idle(first) else {
            throw SlashCommandError(loc("Not switched: Grok is working, or a picker or command list is showing."), reason: .agentNotReady)
        }

        // Find the preset's model in the list. If there is no list (no cache), send it as written.
        let known = models.resolve(preset.model)
        if !models.models.isEmpty, known == nil {
            throw SlashCommandError(loc("'%@' is not in the Grok model list.", preset.model), reason: .presetInvalid)
        }
        let id = known?.id ?? preset.model
        let trimmedEffort = preset.effort.trimmingCharacters(in: .whitespaces)
        var effort: String? = trimmedEffort.isEmpty ? nil : trimmedEffort
        if let known {
            if known.efforts.isEmpty { effort = nil }
            else if let wanted = effort, !known.efforts.contains(wanted) {
                throw SlashCommandError(loc("Grok %@ does not support effort '%@' (%@).", known.name, wanted, known.efforts.joined(separator: ", ")), reason: .presetInvalid)
            }
        }
        let command = "/model \(id)" + (effort.map { " \($0)" } ?? "")
        let expected = known.map { $0.name + (effort.map { " (\($0))" } ?? "") }
        return try run(command: command, requestedModel: id, expectedLabel: expected, effort: effort, first: first, before: before)
    }

    /// Leaves the model alone and raises or lowers only the effort by one step. The current value is known from the label on the input box border.
    private func stepEffortUnguarded(up: Bool, before: DefaultsSnapshot?) throws -> Outcome {
        guard let first = read(), let box = GrokScreen.box(first) else {
            if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
            throw SlashCommandError(loc("Nothing was changed: the Grok input box is not visible."), reason: .agentNotReady)
        }
        if let draft = GrokScreen.draft(first), !draft.isEmpty {
            throw SlashCommandError(loc("Nothing was changed: there is text in the Grok input box. Send or clear it, then press again."), reason: .draftBlocks)
        }
        guard GrokScreen.idle(first), let label = box.label else {
            throw SlashCommandError(loc("Nothing was changed: Grok is working, or a picker or command list is showing."), reason: .agentNotReady)
        }
        let (name, current) = GrokScreen.parse(label: label)
        guard let model = models.model(named: name), !model.efforts.isEmpty, let current, let at = model.efforts.firstIndex(of: current) else {
            throw SlashCommandError(loc("Nothing was changed: the effort levels of the current Grok model (%@) are not known.", label), reason: .agentUIChanged).quoting([label])
        }
        let next = at + (up ? 1 : -1)
        guard model.efforts.indices.contains(next) else {
            let end = SlashCommandError.alreadyAtEnd(up: up, level: current)
            var error = SlashCommandError(end.message, reason: .agentRefused, disposition: .nothingToDo).logging(end.log)
            error.nothingToDo = true
            if let reason = io.lastFailure { throw SlashCommandError(reason, reason: .targetMoved) }
            throw error
        }
        return try run(command: "/model \(model.id) \(model.efforts[next])", requestedModel: model.id, expectedLabel: "\(model.name) (\(model.efforts[next]))", effort: model.efforts[next], first: first, before: before)
    }

    private func run(command: String, requestedModel: String, expectedLabel: String?, effort: String?, first: [String], before: DefaultsSnapshot?) throws -> Outcome {
        func finish(_ error: SlashCommandError) -> SlashCommandError { error }

        try requireInFront()
        try io.sendText(command)
        // Enter is sent only after confirming the text we wrote is «visible» in the input box.
        guard (try poll(timeoutMs: 1500) { GrokScreen.draft($0) == command }) != nil else {
            clear(command)
            throw finish(SlashCommandError(loc("Nothing was sent: the command did not appear in the Grok input box."), reason: .agentUIChanged))
        }
        try requireInFront()
        try io.sendCommit(.enter, expect: { $0.isInput })

        func matches(_ label: String?) -> Bool {
            guard let label else { return false }
            if let expectedLabel { return label.lowercased() == expectedLabel.lowercased() }
            let (shownName, shownEffort) = GrokScreen.parse(label: label)
            guard GrokScreen.key(shownName) == GrokScreen.key(requestedModel) else { return false }
            guard let effort else { return true }
            return shownEffort?.lowercased() == effort.lowercased()
        }
        // Success: the label becomes the target value and the input box is empty. Failure: grok newly answered «unknown» (lines from earlier attempts are not counted).
        let errorsBefore = GrokScreen.errorLines(first)
        // 2.0 asks for the speed after Enter for a model with a Fast option. Keep the speed the session has now.
        let speed = GrokScreen.box(first)?.fast == true ? "Fast" : "Standard"
        var failure: String?
        var speedPicked = false
        var speedFailure: String?
        var targetError: SlashCommandError?
        let landed = try poll(timeoutMs: 4000) { lines in
            let errors = GrokScreen.errorLines(lines)
            if errors.count > errorsBefore.count || (errors.last != errorsBefore.last && !errors.isEmpty) { failure = errors.last; return true }
            if let picker = GrokScreen.speedPicker(lines) {
                if speedPicked { return false }
                speedPicked = true
                do {
                    if picker.cursor != speed {
                        try requireInFront()
                        try io.sendNavigate(speed == "Fast" ? .down : .up)
                        guard (try poll(timeoutMs: 1000) { GrokScreen.speedPicker($0)?.cursor == speed }) != nil else {
                            speedFailure = loc("Stopped: could not choose the speed in Grok's picker.")
                            return true
                        }
                    }
                    try requireInFront()
                    try io.sendCommit(.enter, expect: { $0.isPicker })
                } catch let error as SlashCommandError where error.reason == .targetMoved {
                    targetError = error
                    return true
                } catch {
                    speedFailure = loc("Stopped: could not choose the speed in Grok's picker.")
                    return true
                }
                return false
            }
            guard let box = GrokScreen.box(lines) else { return false }
            // After choosing a speed, the border shows it (`· Fast`): the switch counts only with the speed the session had.
            if speedPicked && box.fast != (speed == "Fast") { return false }
            return matches(box.label) && GrokScreen.draft(lines)?.isEmpty == true
        }
        if let targetError { throw targetError }
        if let speedFailure {
            // Esc only while the speed picker is on screen: an unreadable screen gets nothing.
            // After Enter the command stays in the box while the picker is open, so it is erased only once Esc has visibly closed the picker.
            var backedOut = false
            if let now = read(), GrokScreen.speedPicker(now) != nil, stillInFront() {
                try? io.sendCancel(.escape, expect: { $0.isPicker })
                if (try? poll(timeoutMs: 1000) { GrokScreen.speedPicker($0) == nil && GrokScreen.box($0) != nil }) != nil {
                    clear(command)
                    if let after = read(), GrokScreen.idle(after) { backedOut = true }
                }
            }
            var error = SlashCommandError(speedFailure, reason: .agentUIChanged)
            error.cleanlyAborted = backedOut
            throw finish(error)
        }
        if let failure {
            clear(command)
            let shown = String(failure.prefix(80))
            var error = SlashCommandError(loc("Grok did not accept '%@': %@", command, shown), reason: .agentRefused).quoting([shown])
            if let after = read(), GrokScreen.idle(after) { error.cleanlyAborted = true }
            throw finish(error)
        }
        guard let landed, let label = GrokScreen.box(landed)?.label else {
            clear(command)
            throw finish(SlashCommandError(loc("Stopped: Grok did not respond to '%@'.", command), reason: .agentUIChanged))
        }

        var warning: String?
        if let before {
            // The file has already been written. Restore it right away, and look once more in case of a late write.
            if case .failed(let reason) = defaults.restore(to: before) { warning = loc("Could not put back the default for new sessions: %@", reason) }
            sleep(250)
            if case .failed(let reason) = defaults.restore(to: before) { warning = loc("Could not put back the default for new sessions: %@", reason) }
        }
        return Outcome(confirmations: ["Using \(label)"], warning: warning)
    }
}
