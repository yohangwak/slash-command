import Foundation
@testable import SlashCommandCore

/// OpenCode 2.4: the model dialog filters by the search field (its top line); the variant dialog has no search field.
/// The cursor is drawn as `┃` four columns left of the row text.
final class FakeOpenCode24: TerminalIO {
    var input = ""
    var model = "DeepSeek V4.1 Flash 1017 OpenCode Go"
    var variant = "high"
    var dialog: String?
    var search = ""
    var cursor = 0
    var typed: [String] = []
    let all = ["GLM-5.3 OpenCode Go", "GLM-5.3-Flash OpenRouter", "GLM-5.3-Flash OpenCode Go", "DeepSeek V4.1 Flash 1017 OpenCode Go"]
    let variants = ["Default", "low", "high", "max"]

    func rows() -> [String] {
        if dialog == "variant" { return variants }
        let words = search.lowercased().split(separator: " ")
        return all.filter { row in words.allSatisfy { row.lowercased().contains($0) } }
    }

    func type(_ text: String) throws {
        typed.append(text)
        if dialog == "model" {
            for character in text {
                if character == "\u{7f}" { if !search.isEmpty { search.removeLast() } } else { search.append(character) }
            }
            cursor = 0
        } else if dialog == nil {
            input += text
        }
    }

    func press(_ key: Key) throws {
        switch key {
        case .down: cursor = min(cursor + 1, rows().count - 1)
        case .up: cursor = max(cursor - 1, 0)
        case .escape: dialog = nil; search = ""
        case .backspace: if dialog == nil, !input.isEmpty { input.removeLast() }
        case .enter:
            if dialog == "model" {
                model = rows()[cursor]; dialog = nil; search = ""
            } else if dialog == "variant" {
                variant = variants[cursor]; dialog = nil
            } else if input == "/models" {
                dialog = "model"; search = ""; cursor = 0; input = ""
            } else if input == "/variants" {
                dialog = "variant"; cursor = variants.firstIndex(of: variant) ?? 0; input = ""
            }
        default: break
        }
    }

    func screen() -> [String]? {
        let pad = String(repeating: " ", count: 34)
        var lines = Array(repeating: "", count: 4)
        if let dialog {
            let field = dialog == "variant" ? "Select variant" : (search.isEmpty ? "Search models" : search)
            lines.append(pad + field + String(repeating: " ", count: max(2, 50 - field.count)) + "esc")
            lines.append("")
            for (index, row) in rows().enumerated() {
                let mark = (dialog == "variant" && row == variant) ? "▪" : " "
                lines.append(String(repeating: " ", count: 30) + (index == cursor ? "┃" : " ") + " " + mark + " " + row)
            }
            lines.append("")
            if dialog == "model" { lines.append(pad + "connect integration ctrl+a           favorite ctrl+f") }
        }
        let shown = input.isEmpty ? "Ask anything… \"What is the tech stack of this project?\"" : input
        lines += ["                       ┃", "                       ┃  " + shown, "                       ┃",
                  "                       ┃  Build · \(model) · \(variant)",
                  "                       ╹" + String(repeating: "▀", count: 60),
                  "                       ~/sctest-ws  shift+tab agents  ctrl+p commands"]
        return lines
    }
}

extension FakeOpenCode24: SimAgent {
    func handle(_ bytes: String) { try? type(bytes) }
    func render() -> [String] { screen() ?? [] }
    var truth: SimTruth { dialog != nil ? .ourPicker : .input }
    var simDraft: String? { input }
}
