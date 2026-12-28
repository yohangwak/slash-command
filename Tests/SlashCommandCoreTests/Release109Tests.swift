import Foundation
import XCTest
@testable import SlashCommandCore

final class Release109Tests: XCTestCase {
    // MARK: - UpdateCheck.Version

    func testVersionParsingAndOrdering() {
        XCTAssertEqual(UpdateCheck.Version("v1.0.9")?.string, "1.0.9")
        XCTAssertEqual(UpdateCheck.Version("V2.1")?.string, "2.1.0")
        XCTAssertEqual(UpdateCheck.Version(" 1.0.10 \n")?.string, "1.0.10")
        XCTAssertLessThan(UpdateCheck.Version("1.0.9")!, UpdateCheck.Version("1.0.10")!)
        XCTAssertLessThan(UpdateCheck.Version("1.0.99")!, UpdateCheck.Version("1.1.0")!)
        XCTAssertLessThan(UpdateCheck.Version("1.9.9")!, UpdateCheck.Version("2.0.0")!)
        XCTAssertEqual(UpdateCheck.Version("1.2"), UpdateCheck.Version("1.2.0"))
        // Prereleases, build metadata, and malformed strings are rejected.
        XCTAssertNil(UpdateCheck.Version("1.0.9-beta.1"))
        XCTAssertNil(UpdateCheck.Version("1.0.9+36"))
        XCTAssertNil(UpdateCheck.Version("1"))
        XCTAssertNil(UpdateCheck.Version("1.0.9.1"))
        XCTAssertNil(UpdateCheck.Version("v"))
        XCTAssertNil(UpdateCheck.Version(""))
    }

    // MARK: - UpdateCheck.validatedReleaseURL

    func testValidatedReleaseURLAcceptsOnlyThisReposGitHubReleases() {
        let valid = "https://github.com/yohangwak/slash-command/releases/tag/v1.0.10"
        XCTAssertEqual(UpdateCheck.validatedReleaseURL(valid).absoluteString, valid)

        for bad in [
            nil,
            "",
            "http://github.com/yohangwak/slash-command/releases/tag/v1.0.10",
            "https://evil.example/yohangwak/slash-command/releases/tag/v1.0.10",
            "https://github.com/other/slash-command/releases/tag/v1.0.10",
            "https://github.com/yohangwak/slash-command/releases/../issues",
            "https://user@github.com/yohangwak/slash-command/releases/tag/v1.0.10",
            "https://github.com:8443/yohangwak/slash-command/releases/tag/v1.0.10",
            "javascript:alert(1)",
        ] {
            XCTAssertEqual(UpdateCheck.validatedReleaseURL(bad), ProjectLinks.releases, "Expected fallback for \(String(describing: bad))")
        }
    }

    // MARK: - UpdateCheck.parse

    func testParseNewerVersionReturnsUpdateAvailable() {
        let json = """
        {
          "tag_name": "v1.0.10",
          "html_url": "https://github.com/yohangwak/slash-command/releases/tag/v1.0.10",
          "draft": false,
          "prerelease": false
        }
        """
        let status = UpdateCheck.parse(data: Data(json.utf8), currentVersion: "1.0.9")
        XCTAssertEqual(
            status,
            .updateAvailable(
                current: "1.0.9",
                latest: UpdateCheck.Release(
                    version: "1.0.10",
                    url: URL(string: "https://github.com/yohangwak/slash-command/releases/tag/v1.0.10")!
                )
            )
        )
    }

    func testParseSameOrOlderVersionReturnsUpToDate() {
        let same = Data(#"{"tag_name":"v1.0.9","html_url":"https://github.com/yohangwak/slash-command/releases/tag/v1.0.9"}"#.utf8)
        XCTAssertEqual(UpdateCheck.parse(data: same, currentVersion: "1.0.9"), .upToDate(current: "1.0.9"))

        let older = Data(#"{"tag_name":"v1.0.8"}"#.utf8)
        XCTAssertEqual(UpdateCheck.parse(data: older, currentVersion: "1.0.9"), .upToDate(current: "1.0.9"))
    }

    func testParseRejectsDraftPrereleaseAndMalformedJSON() {
        let draft = Data(#"{"tag_name":"v2.0.0","draft":true}"#.utf8)
        if case .failed = UpdateCheck.parse(data: draft, currentVersion: "1.0.9") {} else { XCTFail("Draft must fail") }

        let pre = Data(#"{"tag_name":"v2.0.0","prerelease":true}"#.utf8)
        if case .failed = UpdateCheck.parse(data: pre, currentVersion: "1.0.9") {} else { XCTFail("Prerelease must fail") }

        let invalid = Data("not json".utf8)
        if case .failed = UpdateCheck.parse(data: invalid, currentVersion: "1.0.9") {} else { XCTFail("Invalid JSON must fail") }
    }

    func testParseFallsBackToReleasesPageWhenHTMLURLIsUntrusted() {
        let json = Data(#"{"tag_name":"v1.0.10","html_url":"https://evil.example/download.dmg"}"#.utf8)
        let status = UpdateCheck.parse(data: json, currentVersion: "1.0.9")
        XCTAssertEqual(
            status,
            .updateAvailable(
                current: "1.0.9",
                latest: UpdateCheck.Release(version: "1.0.10", url: ProjectLinks.releases)
            )
        )
    }

    // MARK: - OpenCode 2.5.1 multi-step cursor polling

    /// Simulates OpenCode 2.5.1's `Select variant` dialog where sending two consecutive Down keys
    /// takes a couple of screen reads before the visible `┃` cursor reaches the target row (`high`).
    private final class LaggingOpenCode25Terminal: TerminalIO {
        private var input = ""
        private var variant = "Default"
        private var dialogOpen = false
        private var cursorRow = 0
        private var pendingCursorRow = 0
        private var redrawDelayReads = 0
        var stuckCursor = false
        var enterCountWhileDialogOpen = 0
        let rows = ["Default", "low", "high"]

        func screen() -> [String]? {
            if redrawDelayReads > 0 {
                redrawDelayReads -= 1
                if redrawDelayReads == 0, !stuckCursor {
                    cursorRow = pendingCursorRow
                }
            }
            if dialogOpen {
                var lines = [
                    "          Select variant          esc",
                    "",
                ]
                for (index, row) in rows.enumerated() {
                    let curMark = index == cursorRow ? "┃" : " "
                    let activeMark = row == variant ? "▪" : " "
                    lines.append("      \(curMark) \(activeMark) \(row)")
                }
                lines.append("")
                return lines
            }
            let modelLine = variant == "Default"
                ? "┃  Build · GLM-5.3-Flash OpenCode Go"
                : "┃  Build · GLM-5.3-Flash OpenCode Go · \(variant)"
            return [
                "┃",
                input.isEmpty ? #"┃  Ask anything… "Fix broken tests""# : "┃  \(input)",
                "┃",
                modelLine,
                "╹▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀",
                "~/project         shift+tab agents  ctrl+p commands",
            ]
        }

        func type(_ text: String) throws {
            input += text
        }

        func press(_ key: Key) throws {
            switch key {
            case .enter:
                if dialogOpen {
                    enterCountWhileDialogOpen += 1
                    variant = rows[cursorRow]
                    dialogOpen = false
                    input = ""
                } else if input == "/variants" {
                    dialogOpen = true
                    cursorRow = 0
                    pendingCursorRow = 0
                    input = ""
                }
            case .down:
                if dialogOpen {
                    pendingCursorRow = min(rows.count - 1, pendingCursorRow + 1)
                    // Simulate render lag when moving multiple steps: cursor stays behind for 2 reads.
                    redrawDelayReads = 2
                }
            case .up:
                if dialogOpen {
                    pendingCursorRow = max(0, pendingCursorRow - 1)
                    redrawDelayReads = 2
                }
            case .escape:
                dialogOpen = false
            case .backspace:
                if !input.isEmpty { input.removeLast() }
            default:
                break
            }
        }
    }

    func testOpenCode25MultiStepCursorWaitsForRedrawBeforeEnter() throws {
        let term = LaggingOpenCode25Terminal()
        let driver = OpenCodeDriver(io: term, sleep: { _ in }, keepDefaults: false)
        let outcome = try driver.apply(AgentPreset(model: "GLM-5.3-Flash OpenCode Go", effort: "high"))
        XCTAssertEqual(outcome.confirmations, ["Using GLM-5.3-Flash OpenCode Go · high"])
        XCTAssertEqual(term.enterCountWhileDialogOpen, 1)
    }

    func testOpenCode25StuckCursorRefusesWithoutPressingEnter() {
        let term = LaggingOpenCode25Terminal()
        term.stuckCursor = true
        let driver = OpenCodeDriver(io: term, sleep: { _ in }, keepDefaults: false)
        XCTAssertThrowsError(try driver.apply(AgentPreset(model: "GLM-5.3-Flash OpenCode Go", effort: "high")))
        XCTAssertEqual(term.enterCountWhileDialogOpen, 0, "Must never press Enter when cursor did not reach the target row")
    }

    func testTestedVersionsIncludeAgy164AndOpenCode251() {
        XCTAssertTrue(AgentVersions.tested[.antigravity]?.contains("1.6.4") == true)
        XCTAssertTrue(AgentVersions.tested[.opencode]?.contains("2.5.1") == true)
    }

    // MARK: - Antigravity 1.5 ↔ 1.6.4 rename compatibility

    func testAntigravity15PresetsResolveAgainst164Picker() {
        let rows164 = [
            AgyScreen.Row(name: "Gemini Neon", current: true, cursor: true),
            AgyScreen.Row(name: "Gemini Carbon", current: false, cursor: false),
            AgyScreen.Row(name: "Gemini Helium", current: false, cursor: false),
            AgyScreen.Row(name: "Gemini Hydrogen", current: false, cursor: false),
            AgyScreen.Row(name: "Orchestrator", current: false, cursor: false),
        ]
        XCTAssertEqual(AgyScreen.matchRow(named: "Gemini 4 Neon", in: rows164)?.name, "Gemini Neon")
        XCTAssertEqual(AgyScreen.matchRow(named: "Gemini 4 Carbon", in: rows164)?.name, "Gemini Carbon")
        XCTAssertEqual(AgyScreen.matchRow(named: "Gemini 4 Hydrogen", in: rows164)?.name, "Gemini Hydrogen")
        XCTAssertEqual(AgyScreen.matchRow(named: "Gemini Neon", in: rows164)?.name, "Gemini Neon")
        XCTAssertNil(AgyScreen.matchRow(named: "Gemini 4 Argon", in: rows164))
    }

    func testNewStarterPresetsResolveAgainstRecordedAgy15PickerFixture() throws {
        struct Fixture: Decodable { let tail: [String] }
        let url = try XCTUnwrap(Bundle.module.url(forResource: "agy-15-picker", withExtension: "json", subdirectory: "Fixtures"))
        let data = try Data(contentsOf: url)
        let lines = try JSONDecoder().decode(Fixture.self, from: data).tail
        let picker = try XCTUnwrap(AgyScreen.picker(lines))
        for slot in SlashCommandConfig.starter.slots {
            if let preset = slot.antigravity {
                XCTAssertNotNil(
                    AgyScreen.matchRow(named: preset.model, in: picker.rows),
                    "Starter preset '\(preset.model)' must resolve on recorded Antigravity 1.5 picker"
                )
            }
        }
        XCTAssertEqual(AgyScreen.matchRow(named: "Gemini Neon", in: picker.rows)?.name, "Gemini 4 Neon")
        XCTAssertEqual(AgyScreen.matchRow(named: "Gemini Carbon", in: picker.rows)?.name, "Gemini 4 Carbon")
        XCTAssertEqual(AgyScreen.matchRow(named: "Gemini Hydrogen", in: picker.rows)?.name, "Gemini 4 Hydrogen")
    }

    func testAntigravityExactMatchTakesPrecedenceAndAmbiguousAliasRefuses() {
        let both = [
            AgyScreen.Row(name: "Gemini 4 Neon", current: true, cursor: true),
            AgyScreen.Row(name: "Gemini Neon", current: false, cursor: false),
        ]
        XCTAssertEqual(AgyScreen.matchRow(named: "Gemini 4 Neon", in: both)?.name, "Gemini 4 Neon")
        XCTAssertEqual(AgyScreen.matchRow(named: "Gemini Neon", in: both)?.name, "Gemini Neon")

        let duplicateTarget = [
            AgyScreen.Row(name: "Gemini Neon", current: false, cursor: true),
            AgyScreen.Row(name: "Gemini-Neon", current: false, cursor: false),
        ]
        XCTAssertNil(AgyScreen.matchRow(named: "Gemini 4 Neon", in: duplicateTarget), "Ambiguous alias target must refuse")
        XCTAssertNil(AgyScreen.matchRow(named: "Gemini Neon", in: duplicateTarget), "Ambiguous exact target must refuse")
    }

    func testAntigravityLaunchOrcaAndT3CodeResolveRenamedModelsBidirectionally() throws {
        let listing164 = "gemini-4-neon-high\tGemini Neon (High)\ngemini-4-carbon-high\tGemini Carbon (High)\n"
        XCTAssertEqual(try Launch.resolve(agent: .antigravity, preset: AgentPreset(model: "Gemini 4 Neon", effort: "high"), listing: listing164).model, "gemini-4-neon-high")
        let listing15 = "gemini-4-neon-high\tGemini 4 Neon (High)\ngemini-4-carbon-high\tGemini 4 Carbon (High)\n"
        XCTAssertEqual(try Launch.resolve(agent: .antigravity, preset: AgentPreset(model: "Gemini Neon", effort: "high"), listing: listing15).model, "gemini-4-neon-high")

        let orca164 = OrcaChatOptions.Options(
            models: [OrcaChatOptions.Model(id: "gemini-4-neon", label: "Gemini Neon", efforts: [])],
            current: [:],
            acceptedSources: [:]
        )
        XCTAssertEqual(orca164.model(for: "Gemini 4 Neon"), .found(orca164.models[0]))
        let orca15 = OrcaChatOptions.Options(
            models: [OrcaChatOptions.Model(id: "gemini-4-neon", label: "Gemini 4 Neon", efforts: [])],
            current: [:],
            acceptedSources: [:]
        )
        XCTAssertEqual(orca15.model(for: "Gemini Neon"), .found(orca15.models[0]))

        let t3Rows164 = [T3CodeChat.ModelRow(rawValue: "Gemini Neon", displayName: "Gemini Neon", providerLabel: "Antigravity", selected: false, isShowMore: false)]
        XCTAssertEqual(T3CodeChat.matchModel("Gemini 4 Neon", in: t3Rows164, agent: .antigravity), .found(0))
        XCTAssertEqual(T3CodeChat.matchModel("Gemini 4 Neon", in: t3Rows164, agent: .codex), .missing)
        let t3Rows15 = [T3CodeChat.ModelRow(rawValue: "Gemini 4 Neon", displayName: "Gemini 4 Neon", providerLabel: "Antigravity", selected: false, isShowMore: false)]
        XCTAssertEqual(T3CodeChat.matchModel("Gemini Neon", in: t3Rows15, agent: .antigravity), .found(0))
    }
}
