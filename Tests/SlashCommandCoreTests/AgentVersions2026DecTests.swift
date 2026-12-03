import XCTest
@testable import SlashCommandCore

/// Screens measured on 2026-12-03 in separately opened test sessions: Grok Build 2.0.9, Antigravity 1.5.23, OpenCode 2.4.3.
final class AgentVersions2026DecTests: XCTestCase {
    struct Fixture: Decodable { let tail: [String] }

    func screen(_ name: String) throws -> [String] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).tail
    }

    // MARK: Antigravity 1.5

    func testAntigravity15IdleUnderTheStatusBlock() throws {
        let idle = try screen("agy-15-idle")
        XCTAssertTrue(AgyScreen.idle(idle))
        XCTAssertEqual(AgyScreen.draft(idle), "")
    }

    func testAntigravity15WorkingAndStartingAreNotIdle() throws {
        let idle = try screen("agy-15-idle")
        let working = idle.map { $0.replacingOccurrences(of: "● READY", with: "⚙ WORKING") }
        XCTAssertFalse(AgyScreen.idle(working))
        let starting = idle.map { $0.replacingOccurrences(of: "● READY", with: "⏳ INITIALIZING") }
        XCTAssertFalse(AgyScreen.idle(starting))
    }

    func testAntigravity15ModeNoticeIsNotADraftButTextIs() throws {
        let idle = try screen("agy-15-idle")
        guard let input = idle.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces) == ">" }) else { return XCTFail("no input line") }
        var notice = idle
        notice[input] = "> Auto mode: edits & safe commands auto-approved (shift+tab to cycle)"
        XCTAssertTrue(AgyScreen.idle(notice))
        var draft = idle
        draft[input] = "> fix the tests"
        XCTAssertFalse(AgyScreen.idle(draft))
        XCTAssertEqual(AgyScreen.draft(draft), "fix the tests")
    }

    func testAntigravity15PickerStillReads() throws {
        let picker = try XCTUnwrap(AgyScreen.picker(try screen("agy-15-picker")))
        XCTAssertEqual(picker.rows.first?.name, "Gemini 4 Neon")
        XCTAssertTrue(picker.rows.first?.current == true)
        XCTAssertEqual(picker.slider?.labels, ["low", "medium", "high", "xhigh"])
        XCTAssertEqual(picker.slider?.selected, 2)
    }

    // MARK: Grok Build 2.0

    func testGrok20IdleWithTheChannelMarkerAtTheEndOfTheHintLine() throws {
        let idle = try screen("grok-20-idle")
        XCTAssertTrue(GrokScreen.idle(idle))
        XCTAssertEqual(GrokScreen.box(idle)?.label, "Grok 4.7 (xhigh)")
        XCTAssertEqual(GrokScreen.box(idle)?.fast, false)
    }

    func testGrok20FastShowsInTheLabel() {
        let border = "╰──────── Grok 4.7 (medium) · Fast · always-approve ─╯"
        XCTAssertTrue(GrokScreen.fast(inBorder: border))
        XCTAssertEqual(GrokScreen.label(inBorder: border), "Grok 4.7 (medium)")
        XCTAssertFalse(GrokScreen.fast(inBorder: "╰──────── Grok 4.7 (medium) · always-approve ─╯"))
    }

    func testGrok20SpeedPicker() throws {
        let speed = try XCTUnwrap(GrokScreen.speedPicker(try screen("grok-20-speed")))
        XCTAssertEqual(speed.cursor, "Standard")
        let active = try XCTUnwrap(GrokScreen.speedPicker(try screen("grok-20-speed-active")))
        XCTAssertEqual(active.cursor, "Standard")
        XCTAssertNil(GrokScreen.speedPicker(try screen("grok-20-idle")))
        XCTAssertFalse(GrokScreen.idle(try screen("grok-20-speed")))
    }

    func testGrok20ModelListInCursorsCatalogShape() throws {
        let json = """
        {"grok_version":"2.0.9","models":{
          "0001":{"name":"grok-4.7","clientDisplayName":"Grok 4.7","parameterDefinitions":[
            {"id":"context","parameterType":{"enumParameter":{"values":[{"value":"256k"},{"value":"500k"}]}}},
            {"id":"reasoning_effort","parameterType":{"enumParameter":{"values":[{"value":"low"},{"value":"medium"},{"value":"high"},{"value":"xhigh"}]}}},
            {"id":"fast","parameterType":{"booleanParameter":{"values":[{"value":"false"},{"value":"true"}]}}}]},
          "0002":{"name":"composer-2.5","clientDisplayName":"Composer 2.5","parameterDefinitions":[
            {"id":"fast","parameterType":{"booleanParameter":{"values":[{"value":"false"},{"value":"true"}]}}}]},
          "0003":{"name":"claude-opus-5-5","clientDisplayName":"Claude Opus 5.5","parameterDefinitions":[
            {"id":"effort","parameterType":{"enumParameter":{"values":[{"value":"max"},{"value":"low"},{"value":"high"}]}}}]},
          "0004":{"name":"glm-5p3","clientDisplayName":"GLM 5.3","parameterDefinitions":[
            {"id":"reasoning","parameterType":{"enumParameter":{"values":[{"value":"low"},{"value":"high"}]}}}]}
        }}
        """
        let models = GrokModels.parseUnified(Data(json.utf8))
        XCTAssertEqual(models.resolve("grok-4.7")?.efforts, ["low", "medium", "high", "xhigh"])
        XCTAssertEqual(models.resolve("Grok 4.7")?.id, "grok-4.7")
        XCTAssertEqual(models.resolve("composer-2.5")?.efforts, [])
        XCTAssertEqual(models.resolve("Claude Opus 5.5")?.efforts, ["low", "high", "max"])
        XCTAssertEqual(models.resolve("glm-5p3")?.efforts, ["low", "high"])
        // The 1.x shape is not read as the 2.0 shape.
        XCTAssertTrue(GrokModels.parseUnified(Data(#"{"models":{"grok-4.7":{"info":{"id":"grok-4.7","name":"Grok 4.7"}}}}"#.utf8)).models.isEmpty)
    }

    // MARK: OpenCode 2.4

    func testOpenCode24ModelDialogWithoutTitle() throws {
        let models = try XCTUnwrap(OpenCodeScreen.dialog(try screen("oc-24-models")))
        XCTAssertEqual(models.title, "Select model")
        XCTAssertEqual(models.search, "")
        XCTAssertEqual(OpenCodeScreen.dialogTitle(try screen("oc-24-models")), "Select model")
        XCTAssertFalse(OpenCodeScreen.idle(try screen("oc-24-models")))
    }

    func testOpenCode24FilteredRowsShowTheCursor() throws {
        let filtered = try XCTUnwrap(OpenCodeScreen.dialog(try screen("oc-24-filtered")))
        XCTAssertEqual(filtered.search, "GLM-5.3")
        XCTAssertEqual(filtered.rows.count, 8)
        XCTAssertEqual(filtered.rows.first?.text, "GLM-5.3 OpenCode Go")
        XCTAssertEqual(filtered.rows.firstIndex(where: \.cursor), 0)
        XCTAssertEqual(filtered.rows.firstIndex { OpenCodeScreen.key($0.text) == OpenCodeScreen.key("GLM-5.3-Flash OpenCode Go") }, 5)
    }

    func testOpenCode24VariantDialogWithoutSearchField() throws {
        let variants = try XCTUnwrap(OpenCodeScreen.dialog(try screen("oc-24-variants")))
        XCTAssertEqual(variants.title, "Select variant")
        XCTAssertEqual(variants.search, "")
        XCTAssertEqual(variants.rows.map(\.text), ["Default", "low", "high", "max"])
        XCTAssertEqual(variants.rows.firstIndex(where: \.cursor), 2)
        XCTAssertEqual(variants.rows.firstIndex(where: \.current), 2)
    }

    func testOpenCode20VariantDialogIsStillReadTheOldWay() throws {
        let old = try XCTUnwrap(OpenCodeScreen.dialog(try screen("oc-variants")))
        XCTAssertEqual(old.title, "Select variant")
        XCTAssertFalse(old.rows.contains(where: \.cursor))
        XCTAssertNil(OpenCodeScreen.dialog24(try screen("oc-variants")))
    }

    func testOpenCode24VariantIsPickedByTheVisibleCursor() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oc24-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let io = FakeOpenCode24()
        let driver = OpenCodeDriver(io: io, sleep: { _ in }, defaults: OpenCodeDefaults(url: url), keepDefaults: false)
        _ = try driver.apply(AgentPreset(model: "GLM-5.3-Flash OpenCode Go", effort: "max"))
        XCTAssertEqual(io.variant, "max")
        XCTAssertFalse(io.typed.contains("max"), "the 2.4 variant dialog cannot be filtered, so nothing is typed into it")
        _ = try driver.stepEffort(up: false)
        XCTAssertEqual(io.variant, "high")
    }

    // MARK: cursor-agent made by Grok's installer

    func testCursorAgentLinkedToGrokIsGrok() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ca-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent(".local/bin")
        let grok = root.appendingPathComponent(".grok/downloads")
        let cursor = root.appendingPathComponent(".local/share/cursor-agent/versions/2026.12.02-8b70b6c")
        for folder in [bin, grok, cursor] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let host = grok.appendingPathComponent("agent-host-2.0.9-macos-aarch64")
        try Data().write(to: host)
        try FileManager.default.createSymbolicLink(at: bin.appendingPathComponent("cursor-agent"), withDestinationURL: host)
        XCTAssertTrue(AgentProcesses.cursorAgentIsGrok("cursor-agent", home: root.path, path: ""))
        XCTAssertTrue(AgentProcesses.cursorAgentIsGrok(bin.appendingPathComponent("cursor-agent").path, home: root.path, path: ""))

        try FileManager.default.removeItem(at: bin.appendingPathComponent("cursor-agent"))
        let real = cursor.appendingPathComponent("cursor-agent")
        try Data().write(to: real)
        try FileManager.default.createSymbolicLink(at: bin.appendingPathComponent("cursor-agent"), withDestinationURL: real)
        XCTAssertFalse(AgentProcesses.cursorAgentIsGrok("cursor-agent", home: root.path, path: ""))
    }
}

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

final class Grok20DriverTests: XCTestCase {
    private func driver(_ io: FakeGrok20) -> GrokDriver {
        let models = GrokModels(models: [GrokModels.Model(id: "grok-4.7", name: "Grok 4.7", efforts: ["low", "medium", "high", "xhigh"]),
                                         GrokModels.Model(id: "grok-4.6", name: "Grok 4.6", efforts: ["low", "medium", "high", "xhigh"])])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grok20-\(UUID().uuidString).toml")
        return GrokDriver(io: io, sleep: { _ in }, models: models, defaults: GrokDefaults(url: url), keepDefaults: false)
    }

    func testStandardSessionStaysStandard() throws {
        let io = FakeGrok20()
        _ = try driver(io).apply(AgentPreset(model: "grok-4.6", effort: "low"))
        XCTAssertEqual(io.label, "Grok 4.6 (low)")
        XCTAssertFalse(io.fast)
        XCTAssertEqual(io.input, "")
    }

    func testFastSessionStaysFast() throws {
        let io = FakeGrok20()
        io.fast = true
        _ = try driver(io).apply(AgentPreset(model: "grok-4.6", effort: "medium"))
        XCTAssertEqual(io.label, "Grok 4.6 (medium)")
        XCTAssertTrue(io.fast)
        _ = try driver(io).stepEffort(up: true)
        XCTAssertEqual(io.label, "Grok 4.6 (high)")
        XCTAssertTrue(io.fast)
    }
}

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

final class OrcaAndHomebrewDetailsTests: XCTestCase {
    #if !os(Windows)
    func testHomebrewAntigravityExecutableIsAntigravity() {
        XCTAssertEqual(AgentProcesses.agent(forCommandLine: "/opt/homebrew/Caskroom/antigravity-cli/1.5.20,6722198040346624/antigravity"), .antigravity)
        XCTAssertEqual(AgentProcesses.agent(forCommandLine: "agy"), .antigravity)
        XCTAssertNil(AgentProcesses.agent(forCommandLine: "/Applications/Antigravity.app/Contents/MacOS/antigravity --type=renderer"))
    }
    #endif

    /// Orca leaves only `❯` of Grok's input row on screen and gives the text as `draft` (measured 2026-12-03, Orca 1.4.287).
    func testOrcaDraftIsPutBackIntoGrokInputBox() {
        let screen = ["  main ~/sctest-ws", "  ╭────────────────────╮", "❯", "  ╰──── Grok 4.7 (high) ─╯",
                      "  Enter:send  │  Opt+Enter:newline  │  Shift+Tab:mode  │  Ctrl+x:shortcuts     [unified]"]
        XCTAssertNil(GrokScreen.box(screen))
        let merged = GrokScreen.lines(screen, draft: "/model grok-4.7 high")
        XCTAssertEqual(GrokScreen.draft(merged), "/model grok-4.7 high")
        XCTAssertEqual(GrokScreen.box(merged)?.label, "Grok 4.7 (high)")
        // Text the person typed is seen as a draft, so nothing is sent.
        XCTAssertFalse(GrokScreen.idle(GrokScreen.lines(screen, draft: "hello")))
        // Other terminals give no draft: unchanged.
        XCTAssertEqual(GrokScreen.lines(screen, draft: nil), screen)
    }
}
