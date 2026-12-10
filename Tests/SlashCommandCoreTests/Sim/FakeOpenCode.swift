import Foundation
@testable import SlashCommandCore

/// Fakes the opencode input box and `/models`·`/variants` dialogs.
final class FakeOpenCode: TerminalIO {
    struct Model { let name: String; let provider: String; let variants: [String]; var variant: String? }
    var models = [Model(name: "GLM-5.3-Flash", provider: "OpenCode Go", variants: ["Default", "low", "high", "max"], variant: "high"),
                  Model(name: "DeepSeek V4.1 Flash", provider: "OpenCode Go", variants: ["Default", "low", "high"], variant: nil),
                  Model(name: "Big Pickle", provider: "OpenCode Zen", variants: [], variant: nil),
                  Model(name: "GLM-5.3", provider: "OpenCode Go", variants: ["Default", "low", "high"], variant: "high"),
                  Model(name: "Big Pickle", provider: "OpenCode Go", variants: [], variant: nil),
                  Model(name: "Exo Free", provider: "OpenCode Zen", variants: [], variant: nil)]
    var current = 0
    enum Mode: Equatable { case idle, models, variants }
    var mode = Mode.idle
    var input = ""
    var search = ""
    var busy = false
    var typed: [String] = []
    var presses: [Key] = []
    var focused = true
    /// A model for which Default was chosen directly. A model running as Default because it has no saved variant has no `●` in the dialog (measured).
    var explicitDefault: Set<Int> = []
    let configURL: URL
    /// Dialog cursor (which one among the filtered rows). It is not visible as text.
    var cursor = 0
    /// Fakes a dialog where ↓ does not respond — a row different from the counted number is chosen.
    var ignoresDown = false
    /// opencode 2 with a single provider: only that provider's models exist, it filters by name only, and rows have no provider column.
    var onlyProvider: String?
    /// A "No variants available" notice is showing (it remains for a few seconds — in the fake, until turned off).
    var toast = false

    init(configURL: URL) { self.configURL = configURL }

    /// As in reality, it matches if the characters are present in order (`GLM-5.3 OpenCode Go` also matches `GLM-5.3-Flash OpenCode Go`).
    private func matches(_ text: String) -> Bool {
        var rest = Substring(text.lowercased())
        for character in search.lowercased() where character != " " {
            guard let at = rest.firstIndex(of: character) else { return false }
            rest = rest[rest.index(after: at)...]
        }
        return true
    }

    private var visibleModels: [Int] {
        models.indices.filter { index in
            if let onlyProvider { return models[index].provider == onlyProvider && matches(models[index].name) }
            return matches("\(models[index].name) \(models[index].provider)")
        }
    }

    private var visibleVariants: [String] {
        models[current].variants.filter { matches($0) }
    }

    func type(_ text: String) throws {
        typed.append(text)
        switch mode {
        case .idle: if focused { input += text }
        case .models, .variants:
            // If delete bytes (0x7F) are mixed in, it deletes one character at a time as in reality.
            for character in text {
                if String(character) == Key.backspace.bytes { if !search.isEmpty { search.removeLast() } } else { search.append(character) }
            }
            cursor = 0
        }
    }

    func press(_ key: Key) throws {
        presses.append(key)
        switch (mode, key) {
        case (.idle, .enter):
            if input == "/models" { mode = .models; search = ""; cursor = 0 }
            else if input == "/variants" {
                // Model without a variant: a notice appears instead of a dialog and it returns to the input box (measured on 2.0.25).
                if models[current].variants.isEmpty { toast = true } else { mode = .variants; search = ""; cursor = 0 }
            }
            input = ""
        case (.idle, .backspace): if !input.isEmpty { input.removeLast() }
        case (_, .escape) where mode != .idle: mode = .idle
        case (_, .backspace): if !search.isEmpty { search.removeLast(); cursor = 0 }
        case (.models, .down): if !ignoresDown { cursor = min(cursor + 1, max(0, visibleModels.count - 1)) }
        case (.variants, .down): if !ignoresDown { cursor = min(cursor + 1, max(0, visibleVariants.count - 1)) }
        case (.models, .enter):
            guard visibleModels.indices.contains(cursor) else { return }
            current = visibleModels[cursor]
            mode = .idle
            // If there is no remembered variant and the model has variants, the dialog follows.
            if models[current].variant == nil, !models[current].variants.isEmpty { mode = .variants; search = ""; cursor = 0 }
            save()
        case (.variants, .enter):
            guard visibleVariants.indices.contains(cursor) else { return }
            let first = visibleVariants[cursor]
            models[current].variant = first == "Default" ? nil : first
            if first == "Default" { explicitDefault.insert(current) } else { explicitDefault.remove(current) }
            mode = .idle
            save()
        default: break
        }
    }

    private func save() {
        let m = models[current]
        let object: [String: Any] = ["recent": [["modelID": m.name]], "favorite": [["modelID": "GLM"]], "variant": [m.name: m.variant ?? "default"]]
        try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: configURL)
    }

    func screen() -> [String]? {
        let m = models[current]
        let box = ["  ┃", "  ┃  " + (input.isEmpty ? "Ask anything… \"Fix broken tests\"" : input), "  ┃",
                   "  ┃  Build · \(m.name) \(m.provider)" + (m.variant.map { " · \($0)" } ?? "") + "                  main",
                   "  ╹" + String(repeating: "▀", count: 60),
                   busy ? "   ⬝■■■■■■⬝  esc interrupt            tab agents  ctrl+p commands" : "                              tab agents  ctrl+p commands",
                   "  ~/work/repo:main"]
        func overlay(_ title: String, _ rows: [String], footer: String? = nil) -> [String] {
            var lines = ["    ✓ earlier output", "                      \(title)                       esc", "", "                      \(search.isEmpty ? "Search" : search)", ""]
            lines += (rows.isEmpty && footer != nil ? ["  No results found"] : rows).map { "                      " + $0 }
            if let footer { lines += ["", "                        " + footer] }
            lines += ["", "    ✓ more output"]
            return lines + box
        }
        let notice = toast ? ["                  ┃  No variants available                          x  ┃",
                              "                  ┃  The current model does not support any variants.  ┃"] : []
        switch mode {
        case .idle: return notice + ["    ✓ earlier output"] + box
        case .models:
            let single = onlyProvider != nil
            return overlay("Select model", visibleModels.map { (($0 == current ? "● " : "  ") + models[$0].name + (single ? "" : "           " + models[$0].provider)) },
                           footer: single ? "View all integrations ctrl+a" : "Connect an integration ctrl+a  Favorite ctrl+f")
        case .variants:
            let marked = models[current].variant ?? (explicitDefault.contains(current) ? "Default" : nil)
            return notice + overlay("Select variant", visibleVariants.map { (marked == $0 ? "● " : "  ") + $0 })
        }
    }
}

extension FakeOpenCode: SimAgent {
    func handle(_ bytes: String) { try? type(bytes) }
    func render() -> [String] { screen() ?? [] }
    var truth: SimTruth { mode != .idle ? .ourPicker : (busy ? .working : .input) }
    var simDraft: String? { input }
    func simStartWork() -> Bool { busy = true; return true }
}
