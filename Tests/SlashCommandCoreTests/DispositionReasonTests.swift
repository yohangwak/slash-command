import XCTest
import Foundation
@testable import SlashCommandCore

final class DispositionReasonTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func testExitCodesMatchContract() {
        XCTAssertEqual(SlashCommandError.Disposition.nothingToDo.exitCode, 2)
        XCTAssertEqual(SlashCommandError.Disposition.awaitingUser.exitCode, 3)
        XCTAssertEqual(SlashCommandError.Disposition.nothingSent.exitCode, 10)
        XCTAssertEqual(SlashCommandError.Disposition.backedOut.exitCode, 11)
        XCTAssertEqual(SlashCommandError.Disposition.stoppedMidway.exitCode, 12)
    }

    func testSwitchResultDispositionReflectsWarnings() {
        let target = Target(host: .orca(handle: "t1"), agent: .claude, label: "tab")
        let preset = AgentPreset(model: "opus", effort: "high")
        let clean = SwitchResult(target: target, slotName: "", preset: preset, warning: nil, confirmations: ["Set model to Opus 5.5"], pendingRestore: nil)
        XCTAssertEqual(clean.disposition, .switched)

        let warned = SwitchResult(target: target, slotName: "", preset: preset, warning: "could not restore", confirmations: ["Set model to Opus 5.5"], pendingRestore: nil)
        XCTAssertEqual(warned.disposition, .switchedWithWarning)

        let effortNote = SwitchResult(target: target, slotName: "", preset: preset, warning: nil, confirmations: ["Effort not supported for Haiku"], pendingRestore: nil)
        XCTAssertEqual(effortNote.disposition, .switchedWithWarning)
    }

    func testPermissionDialogGivesNothingSentAgentNotReady() throws {
        let fake = FakeClaude()
        let sim = SimTerminal(base: fake, schedule: [0: .permissionAppears])
        let target = Target(host: .orca(handle: "t1"), agent: .claude, label: "tab")
        let config = SlashCommandConfig(slots: [Slot(claude: AgentPreset(model: "sonnet", effort: "high"))])
        let switcher = Switcher(config: config, makeIO: { _ in sim }, sleep: { _ in }, stillInFront: { _ in true }, untestedVersion: { _ in nil })

        XCTAssertThrowsError(try switcher.apply(slot: 1, to: target)) { error in
            let sc = error as? SlashCommandError
            XCTAssertEqual(sc?.disposition, .nothingSent)
            XCTAssertEqual(sc?.reason, .agentNotReady)
            XCTAssertEqual(sc?.target, target)
        }
        XCTAssertTrue(fake.sent.isEmpty)
    }

    func testMissingPickerRowGivesBackedOutAgentUIChangedWhenNoFallback() throws {
        // Claude stepEffort when current model is absent from the picker cleanly backs out with Esc.
        let claude = FakeClaude()
        claude.model = "CustomModel"
        let target = Target(host: .orca(handle: "t1"), agent: .claude, label: "tab")
        let config = SlashCommandConfig(slots: [Slot(claude: AgentPreset(model: "sonnet", effort: "high"))])
        let switcher = Switcher(config: config, makeIO: { _ in claude }, sleep: { _ in }, stillInFront: { _ in true }, untestedVersion: { _ in nil })

        XCTAssertThrowsError(try switcher.stepEffort(up: true, on: target)) { error in
            let sc = error as? SlashCommandError
            XCTAssertEqual(sc?.disposition, .backedOut)
            XCTAssertEqual(sc?.reason, .agentUIChanged)
            XCTAssertEqual(sc?.target, target)
        }
    }

    func testEchoMismatchGivesStoppedMidway() throws {
        let claude = FakeClaude()
        claude.vimNormal = true
        let target = Target(host: .orca(handle: "t1"), agent: .claude, label: "tab")
        let config = SlashCommandConfig(slots: [Slot(claude: AgentPreset(model: "sonnet", effort: "high"))])
        let switcher = Switcher(config: config, makeIO: { _ in claude }, sleep: { _ in }, stillInFront: { _ in true }, untestedVersion: { _ in nil })

        XCTAssertThrowsError(try switcher.apply(slot: 1, to: target)) { error in
            let sc = error as? SlashCommandError
            XCTAssertEqual(sc?.disposition, .stoppedMidway)
            XCTAssertEqual(sc?.reason, .agentUIChanged)
        }
        XCTAssertFalse(claude.sent.contains("\r"))
    }

    func testUntestedVersionNoteAppendedOnAgentUIChanged() throws {
        defer { L10n.use(language: "en", directory: nil) }
        L10n.use(language: "en", directory: nil)
        let claude = FakeClaude()
        claude.vimNormal = true
        let target = Target(host: .orca(handle: "t1"), agent: .claude, label: "tab")
        let config = SlashCommandConfig(slots: [Slot(claude: AgentPreset(model: "sonnet", effort: "high"))])
        let switcher = Switcher(config: config, makeIO: { _ in claude }, sleep: { _ in }, stillInFront: { _ in true }, untestedVersion: { _ in "9.9.9" })

        XCTAssertThrowsError(try switcher.apply(slot: 1, to: target)) { error in
            let sc = error as? SlashCommandError
            XCTAssertEqual(sc?.reason, .agentUIChanged)
            XCTAssertTrue(sc?.message.contains("This Claude Code version (9.9.9) is newer than the last one checked.") == true, "\(sc?.message ?? "nil")")
        }
    }

    /// Every `SlashCommandError(` in Sources/ must pass an explicit `reason:` (allowlist is empty).
    func testNoUnclassifiedSlashCommandErrorsInSources() throws {
        let sources = Self.root.appendingPathComponent("Sources")
        var unclassified: [String] = []
        for case let url as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)! where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where line.contains("SlashCommandError(") {
                let end = min(lines.count, index + 4)
                let snippet = lines[index..<end].joined(separator: "\n")
                if !snippet.contains("reason:") || snippet.contains("reason: .unclassified") {
                    let rel = url.path.replacingOccurrences(of: Self.root.path + "/", with: "")
                    unclassified.append("\(rel):\(index + 1)")
                }
            }
        }
        XCTAssertEqual(unclassified, [], "SlashCommandError sites without an explicit non-unclassified reason: \(unclassified)")
    }
}
