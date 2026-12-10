import Foundation
@testable import SlashCommandCore

/// Grok Build 2.0: after `/model <model> <effort>` + Enter, a model with a Fast option asks for the speed (cursor always on Standard).
final class FakeGrok20: TerminalIO {
    var input = ""
    var label = "Grok 4.7 (high)"
    var fast = false
    var speedFor: String?
    var speedCursor = 0
    var pending: (name: String, effort: String?)?
    let known: [String: (name: String, efforts: [String])] = ["grok-4.7": ("Grok 4.7", ["low", "medium", "high", "xhigh"]),
                                                               "grok-4.6": ("Grok 4.6", ["low", "medium", "high", "xhigh"])]

    func type(_ text: String) throws { input += text }
    func press(_ key: Key) throws {
        switch key {
        case .backspace: if !input.isEmpty { input.removeLast() }
        case .down: if speedFor != nil { speedCursor = 1 }
        case .up: if speedFor != nil { speedCursor = 0 }
        case .escape: speedFor = nil; pending = nil
        case .enter:
            if speedFor != nil, let pending {
                label = pending.name + (pending.effort.map { " (\($0))" } ?? "")
                fast = speedCursor == 1
                speedFor = nil
                self.pending = nil
                input = ""
                return
            }
            let words = input.split(separator: " ").map(String.init)
            guard words.count >= 2, words[0] == "/model", let model = known[words[1]] else { return }
            pending = (model.name, words.count > 2 ? words[2] : nil)
            speedFor = words[1]
            speedCursor = 0
        default: break
        }
    }

    func screen() -> [String]? {
        let width = 70
        var lines = ["  master ~/sctest-ws"]
        if speedFor != nil {
            lines.append("  " + String(repeating: "─", count: width) + "2─")
            lines.append(speedCursor == 0 ? "    ❯ Standard" : "      Standard")
            lines.append(speedCursor == 1 ? "    ❯ Fast" : "      Fast")
            lines.append("  " + String(repeating: "─", count: width + 2))
        }
        let tail = label + (fast ? " · Fast" : "") + " · always-approve"
        lines.append("  ╭" + String(repeating: "─", count: width) + "╮")
        lines.append("  │ ❯ " + input + String(repeating: " ", count: max(0, width - 3 - input.count)) + "│")
        lines.append("  ╰" + String(repeating: "─", count: max(1, width - tail.count - 3)) + " \(tail) ─╯")
        lines.append(input.isEmpty ? "  Shift+Tab:mode  │  Ctrl+x:shortcuts        [unified]"
                                   : "  Enter:send  │  Opt+Enter:newline  │  Shift+Tab:mode  │  Ctrl+x:shortcuts     [unified]")
        return lines
    }
}

extension FakeGrok20: SimAgent {
    func handle(_ bytes: String) { try? type(bytes) }
    func render() -> [String] { screen() ?? [] }
    var truth: SimTruth { speedFor != nil ? .confirm : .input }
    var simDraft: String? { input }
}
