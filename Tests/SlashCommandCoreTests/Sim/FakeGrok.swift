import Foundation
@testable import SlashCommandCore

/// Fakes the grok input box and `/model` command. The settings file also gets `[models]` appended as in reality.
final class FakeGrok: TerminalIO {
    var input = ""
    var label: String
    var busy = false
    var errors: [String] = []
    let known: [String: (name: String, efforts: [String])]
    let configURL: URL
    var typed: [String] = []
    var ignoreEnter = false
    /// Permission mode attached after the label (` · always-approve`). 1.0.50.
    var mode = ""

    init(label: String = "Grok 4.7 (high)", configURL: URL,
         known: [String: (name: String, efforts: [String])] = ["grok-4.7": ("Grok 4.7", ["low", "medium", "high", "xhigh"])]) {
        self.label = label
        self.configURL = configURL
        self.known = known
    }

    func type(_ text: String) throws { typed.append(text); input += text }
    func press(_ key: Key) throws {
        switch key {
        case .backspace: if !input.isEmpty { input.removeLast() }
        case .enter:
            if ignoreEnter { return }
            run()
        default: break
        }
    }

    private func run() {
        defer { input = "" }
        let words = input.split(separator: " ").map(String.init)
        guard words.count >= 2, words[0] == "/model" else { return }
        guard let model = known[words[1]] else { errors.append("  Unknown model: \(words[1])"); return }
        let effort = words.count > 2 ? words[2] : nil
        label = model.name + (effort.map { " (\($0))" } ?? "")
        var text = (try? String(contentsOf: configURL, encoding: .utf8)) ?? ""
        text += "\n[models]\ndefault = \"\(words[1])\"\n" + (effort.map { "default_reasoning_effort = \"\($0)\"\n" } ?? "")
        try? text.write(to: configURL, atomically: true, encoding: .utf8)
    }

    func screen() -> [String]? {
        var lines = ["  Read Terms and Privacy Policy."] + errors
        let width = 60
        lines.append("  ╭" + String(repeating: "─", count: width) + "╮")
        lines.append("  │ ❯ " + input + String(repeating: " ", count: max(0, width - 3 - input.count)) + "│")
        lines.append("  ╰" + String(repeating: "─", count: max(1, width - label.count - mode.count - 4)) + " \(label)\(mode) ─╯")
        lines.append(busy ? "  Esc:interrupt  │  Ctrl+x:shortcuts" : (input.isEmpty ? "  Shift+Tab:mode  │  Ctrl+x:shortcuts" : "  Enter:send  │  Shift+Tab:mode  │  Ctrl+x:shortcuts"))
        return lines
    }
}

extension FakeGrok: SimAgent {
    func handle(_ bytes: String) { try? type(bytes) }
    func render() -> [String] { screen() ?? [] }
    var truth: SimTruth { busy ? .working : .input }
    var simDraft: String? { input }
    func simStartWork() -> Bool { busy = true; return true }
}
