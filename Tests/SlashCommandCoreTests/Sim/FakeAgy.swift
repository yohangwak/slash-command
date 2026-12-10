import Foundation
@testable import SlashCommandCore

/// Fakes the agy input line and `/model` picker.
final class FakeAgy: TerminalIO {
    struct Model { let name: String; let efforts: [String]; var effort: Int }
    var models = [Model(name: "Gemini 3.8 Flash", efforts: ["low", "medium", "high"], effort: 2),
                  Model(name: "Gemini 3.7 Flash", efforts: ["medium", "high"], effort: 0),
                  Model(name: "GPT-OSS 120B (Medium)", efforts: [], effort: 0)]
    var current = 0
    var picker = false
    var cursor = 0
    var input = ""
    var busy = false
    var echoes: [String] = []     // the replies below `> /model`
    var typed: [String] = []
    var presses: [Key] = []
    let configURL: URL
    var wraps = false

    init(configURL: URL) { self.configURL = configURL }

    func type(_ text: String) throws { typed.append(text); if !picker { input += text } }

    func press(_ key: Key) throws {
        presses.append(key)
        if !picker {
            if key == .enter {
                if input == "/model" { picker = true; cursor = current; echoes.append("") }
                input = ""
            } else if key == .backspace, !input.isEmpty { input.removeLast() }
            return
        }
        switch key {
        case .up: cursor = max(0, cursor - 1)
        case .down: cursor = min(models.count - 1, cursor + 1)
        case .left, .right:
            let m = models[cursor]
            guard !m.efforts.isEmpty else { return }
            let step = key == .right ? 1 : -1
            let next = models[cursor].effort + step
            models[cursor].effort = wraps ? (next + m.efforts.count) % m.efforts.count : min(max(next, 0), m.efforts.count - 1)
        case .escape: picker = false; echoes[echoes.count - 1] = "Exited /model command"
        case .enter:
            current = cursor
            picker = false
            let m = models[current]
            echoes[echoes.count - 1] = "Model set to \(m.name)" + (m.efforts.isEmpty ? "" : " (\(m.efforts[m.effort].capitalized))")
            let object: [String: Any] = ["model": echoes.last!.replacingOccurrences(of: "Model set to ", with: ""), "theme": "dark"]
            try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: configURL)
        default: break
        }
    }

    func screen() -> [String]? {
        let rule = String(repeating: "─", count: 60)
        if picker {
            var lines = ["Switch Model", "", "  Search:", " " + String(repeating: "─", count: 20), ""]
            for (index, m) in models.enumerated() { lines.append((index == cursor ? "> " : "  ") + m.name + (index == current ? "      (current)" : "")) }
            lines.append("")
            let m = models[cursor]
            if !m.efforts.isEmpty {
                // Dots are spaced 14 columns apart per level, names are centered below the dot.
                var dots = Array("  Effort  ◂ ")
                var names = Array(String(repeating: " ", count: dots.count))
                for (i, e) in m.efforts.enumerated() {
                    dots += Array(i == m.effort ? "◉" : "●")
                    names += Array(e)
                    if i < m.efforts.count - 1 { dots += Array(String(repeating: "━", count: 14)); names += Array(String(repeating: " ", count: 14 - e.count + 0)) }
                }
                lines.append(String(dots) + " ▸")
                lines.append(String(names))
                // Align so the name is in the same column as the dot (dot position = name start column + 0).
            }
            lines += ["", "Keyboard: ↑/↓ Navigate  ←/→ Effort  enter Select  esc Go Back"]
            return lines
        }
        var lines = echoes.flatMap { ["> /model", "  ⎿  \($0)"] }
        if busy { lines += ["⣽  Working..."] }
        lines += [rule, ">" + (input.isEmpty ? "" : " " + input), rule, busy ? "esc to cancel" : "? for shortcuts        \(models[current].name)"]
        return lines
    }
}

extension FakeAgy: SimAgent {
    func handle(_ bytes: String) { try? type(bytes) }
    func render() -> [String] { screen() ?? [] }
    var truth: SimTruth { picker ? .ourPicker : (busy ? .working : .input) }
    var simDraft: String? { input }
    func simStartWork() -> Bool { busy = true; return true }
}
