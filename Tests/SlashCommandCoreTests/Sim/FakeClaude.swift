import Foundation
@testable import SlashCommandCore

/// Fakes claude. The screen is drawn in the same form as received from claude 2.1.289 on 2026-10-06.
final class FakeClaude: TerminalIO {
    enum Stage: Equatable { case prompt, picker, confirm }
    var stage = Stage.prompt
    var rows = ["Default (recommended)", "Opus 5.5", "Fable 5.1", "Sonnet 5.5", "Haiku 4.5", "Opus 5"]
    var efforts = ["low", "medium", "high", "xhigh", "max"]
    var model = "Opus 5.5"
    var effort = "high"
    var cursor = 0
    var pickerEffort = 0
    var draft = ""
    /// Vim editing mode in NORMAL state: the input box is drawn as usual, but typed characters do not go into it.
    var vimNormal = false
    /// Ctrl+S does not stash the draft: what is typed after it lands behind the draft.
    var stashFails = false
    /// Prompts sent to the agent by an Enter that was meant for a command.
    var submitted: [String] = []
    /// What the input box shows: the draft, or what was typed after Ctrl+S stashed it.
    var box: String { draft + line }
    var stashed: String?
    var line = ""
    /// Conversation lines. When idle, a command remains as `❯ /model …` with `⎿ result` below it.
    var transcript: [String] = []
    /// While working, the result appears only as a notice line above the input box.
    var notice: String?
    private var command = "/model"

    private func say(_ text: String) {
        if busy { notice = text } else { transcript += ["❯ \(command)", "  ⎿  \(text)"] }
    }
    var sent: [String] = []
    /// When true, discards all incoming characters (a situation where input does not reach this session).
    var ignoresInput = false
    /// Asks once more when changing the model mid-conversation ("Switch model?").
    var asksBeforeSwitching = false
    /// Also asks once more when changing only effort mid-conversation ("Change effort level?").
    var asksBeforeEffortChange = false
    private var askingAboutEffort = false
    /// While working, the result appears as a notice line, not a conversation line.
    var busy = false
    /// Confirmation method: "s" (this session only) · "enter" (save as default) · "command" (/model X)
    var confirmedBy: String?
    /// File where `/model X`, `/effort Y`, and Enter confirmation write the default.
    var settings: URL?
    /// Short window: the picker shows only this many rows from the cursor row, and the rest below folds into `… +N models` (measured: 1 row at 90×14).
    var windowRows: Int?
    /// Shorter window: the picker is cut off down to its bottom hint line (measured: 11 rows).
    var hintCutOff = false
    /// When false, effort does not wrap from the end to the other side (measured on 2.1.296). True is how 2.1.289 behaves.
    var effortWraps = true
    /// When true and effort is `max`, two more description lines are added and push the hint line off the screen (short window, measured on 2.1.296).
    var maxNoteHidesHint = false
    private var writes = 0
    private let rule = String(repeating: "─", count: 30)

    private func saveDefault(_ model: String) {
        guard let settings else { return }
        writes += 1
        try? Data("{\n  \"model\": \"\(model)\"\n}".utf8).write(to: settings)
        try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2_000_000 + Double(writes))],
                                               ofItemAtPath: settings.path)
    }

    private func supportsEffort(_ model: String) -> Bool { !model.hasPrefix("Haiku") }

    private func finishCommand() {
        stage = .prompt
        if let stashed { draft = stashed }
        stashed = nil
    }

    private func confirm(session: Bool) {
        model = rows[cursor]
        var text = "Set model to \(model)" + (session ? " for this session only" : "")
        if supportsEffort(model) {
            effort = efforts[pickerEffort]
            text += " with \(effort) effort"
        }
        if !session { text += " and saved as your default for new sessions"; saveDefault(model) }
        say(text)
        confirmedBy = session ? "s" : "enter"
        finishCommand()
    }

    private var askedByCommand = false

    private func applyCommand(_ found: String) {
        model = found
        say("Set model to \(found) and saved as your default for new sessions")
        saveDefault(found)
        confirmedBy = "command"
    }

    private func run(_ command: String) {
        self.command = command
        if command == "/model" {
            stage = .picker
            cursor = rows.firstIndex(of: model) ?? 0
            pickerEffort = efforts.firstIndex(of: effort) ?? 0
        } else if command.hasPrefix("/model ") {
            let wanted = String(command.dropFirst("/model ".count)).lowercased()
            if let found = rows.first(where: { $0.lowercased().hasPrefix(wanted) }) {
                if asksBeforeSwitching, found != model {
                    // Changing by command also shows the same confirmation window. Nothing is written before it is answered.
                    cursor = rows.firstIndex(of: found) ?? 0
                    askedByCommand = true
                    stage = .confirm
                    return
                }
                applyCommand(found)
            } else {
                say("Model '\(wanted)' not found")
            }
            finishCommand()
        } else if command.hasPrefix("/effort ") {
            effort = String(command.dropFirst("/effort ".count))
            if effort == "max" {
                // max applies to this session only and the defaults file is not rewritten (measured on 2.1.283).
                say("Set effort level to max (this session only): …")
            } else {
                say("Set effort level to \(effort) (saved as your default for new sessions): …")
                saveDefault(model)
            }
            finishCommand()
        }
    }

    func type(_ text: String) throws {
        sent.append(text)
        if ignoresInput { return }
        var rest = Substring(text)
        while !rest.isEmpty {
            let arrows: [(String, () -> Void)] = [
                ("\u{1B}[A", { self.cursor = max(0, self.cursor - 1) }),
                ("\u{1B}[B", { self.cursor = min(self.rows.count - 1, self.cursor + 1) }),
                ("\u{1B}[C", {
                    if self.effortWraps { self.pickerEffort = (self.pickerEffort + 1) % self.efforts.count }
                    else { self.pickerEffort = min(self.efforts.count - 1, self.pickerEffort + 1) }
                }),
                ("\u{1B}[D", {
                    if self.effortWraps { self.pickerEffort = (self.pickerEffort + self.efforts.count - 1) % self.efforts.count }
                    else { self.pickerEffort = max(0, self.pickerEffort - 1) }
                }),
            ]
            if let arrow = arrows.first(where: { rest.hasPrefix($0.0) }) {
                if stage == .picker { arrow.1() }
                rest = rest.dropFirst(arrow.0.count)
                continue
            }
            let key = rest.removeFirst()
            if stage == .prompt, vimNormal {
                // NORMAL mode: the keys are editing commands, nothing goes into the box; Enter sends what the box already holds.
                if key == "\r", !draft.isEmpty { submitted.append(draft); draft = "" }
                continue
            }
            switch (stage, key) {
            case (.prompt, "\u{13}") where !stashFails: stashed = draft; draft = ""
            case (.prompt, "\u{13}"): break
            case (.prompt, "\u{7F}"): if !line.isEmpty { line.removeLast() } else if !draft.isEmpty { draft.removeLast() }
            case (.prompt, "\r"): let command = line; line = ""; run(command)
            case (.prompt, _): line.append(key)
            case (.picker, "s"), (.picker, "\r"):
                if asksBeforeSwitching, rows[cursor] != model, key == "s" {
                    askingAboutEffort = false
                    stage = .confirm
                } else if asksBeforeEffortChange, rows[cursor] == model, efforts[pickerEffort] != effort, key == "s" {
                    askingAboutEffort = true
                    stage = .confirm
                } else {
                    confirm(session: key == "s")
                }
            case (.picker, "\u{1B}"): say("Kept model as \(model)"); finishCommand()
            case (.confirm, "\r") where askedByCommand: askedByCommand = false; applyCommand(rows[cursor]); finishCommand()
            case (.confirm, "\r"): confirm(session: true)
            case (.confirm, "2"), (.confirm, "\u{1B}"):
                // If the question came from the picker, return to the picker (measured on 2.1.289). If it came from a command, it just ends.
                if askedByCommand { askedByCommand = false; say("Kept model as \(model)"); finishCommand() } else { stage = .picker }
            default: break
            }
        }
    }

    func press(_ key: Key) throws { try type(key.bytes) }

    func screen() -> [String]? {
        let shown = Array(transcript.suffix(6)) + (notice.map { [String(repeating: " ", count: 20) + $0] } ?? [])
        switch stage {
        case .prompt:
            return shown + [rule, box.isEmpty ? "❯" : "❯ \(box)", rule, "  ⏵⏵ auto mode on"]
        case .picker:
            var list = rows.enumerated().map { index, name in
                "   \(index == cursor ? "❯" : " ") \(index + 1).  \(name)\(name == model ? " ✔" : "")             설명"
            }
            if let windowRows {
                let start = min(cursor, max(0, rows.count - windowRows))
                let end = min(rows.count, start + windowRows)
                list = Array(list[start..<end]) + (end < rows.count ? ["      … +\(rows.count - end) models"] : [])
            }
            let level = efforts[pickerEffort]
            let effortLine = supportsEffort(rows[cursor])
                ? "   ● \(level == "xhigh" ? "xHigh" : level.capitalized) effort ←/→ to adjust"
                : "   ○ Effort not supported for \(rows[cursor])"
            return shown + ["   Select model", "   Switch between Claude models. Your pick becomes the default for new sessions."]
                + list + [effortLine]
                + (maxNoteHidesHint && level == "max" ? ["   May use excessive tokens resulting in long response times or", "   overthinking. Use sparingly for the hardest tasks."] : [])
                + (hintCutOff || (maxNoteHidesHint && level == "max") ? [] : ["   Enter to set as default · s to use this session only · Esc to cancel"])
        case .confirm:
            return shown + [askingAboutEffort ? "   Change effort level?" : "   Switch model?",
                            "   Your next response will be slower and use more tokens",
                            "   ❯ 1. Yes, switch to \(askingAboutEffort ? efforts[pickerEffort] : rows[cursor])", "     2. No, go back"]
        }
    }

    func snapshot() -> ScreenSnapshot? {
        screen().map { ScreenSnapshot(lines: $0, draft: box) }
    }
}

extension FakeClaude: SimAgent {
    func handle(_ bytes: String) { try? type(bytes) }
    func render() -> [String] { screen() ?? [] }
    var truth: SimTruth {
        switch stage {
        case .prompt: return busy ? .working : .input
        case .picker: return .ourPicker
        case .confirm: return .confirm
        }
    }
    var simDraft: String? { draft }
    func simStartWork() -> Bool { busy = true; return true }
}
