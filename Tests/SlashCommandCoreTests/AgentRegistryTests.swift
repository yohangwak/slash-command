import XCTest
import Foundation
@testable import SlashCommandCore

final class AgentRegistryTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private struct FakeExtraDriver: AgentDriver {
        static let agent: Agent = .claude
        static let displayName = "Extra"
        static var grammar: any AgentGrammar { ClaudeGrammar() }
        static func matches(commandLine: String) -> Bool { false }
        static func inputVisible(_ screen: [String]) -> Bool { false }
        static func apply(_ preset: AgentPreset, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome {
            DriverOutcome(confirmations: [], warning: nil)
        }
        static func stepEffort(up: Bool, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome {
            DriverOutcome(confirmations: [], warning: nil)
        }
        static func summarize(_ confirmations: [String]) -> (model: String?, effort: String?, effortKnown: Bool) { (nil, nil, true) }
        static var launch: LaunchSpec {
            LaunchSpec(listing: nil, resolve: { preset, _, _ in Launch.Resolved(model: preset.model, note: nil) }, command: { _, _, _ in [] })
        }
        static let testedVersions: [String] = []
    }

    static func matchesAgentEnum(_ drivers: [any AgentDriver.Type]) -> Bool {
        let registered = drivers.map { $0.agent }
        return registered.count == Agent.allCases.count && Set(registered) == Set(Agent.allCases)
    }

    func testRegistryIsOneToOneWithAgentEnumAndRejectsExtraDriver() {
        XCTAssertTrue(Self.matchesAgentEnum(Agents.all))
        XCTAssertEqual(Agents.all.map { $0.agent }, Agent.allCases)
        XCTAssertEqual(Agents.displayList, "Claude Code · Codex · Grok · Antigravity · OpenCode")
        // Positive control: adding a 6th driver to a copy breaks the 1:1 invariant.
        var copy = Agents.all
        copy.append(FakeExtraDriver.self)
        XCTAssertFalse(Self.matchesAgentEnum(copy))
    }

    func testEveryRegisteredDriverHasAtLeastOneInputFixtureInManifest() throws {
        struct Entry: Decodable {
            let file: String
            let agent: String
            let state: String
        }
        let url = Self.root.appendingPathComponent("Tests/SlashCommandCoreTests/Fixtures/manifest.json")
        let data = try Data(contentsOf: url)
        let entries = try JSONDecoder().decode([Entry].self, from: data)
        for driver in Agents.all {
            let inputs = entries.filter { $0.agent == driver.agent.rawValue && $0.state == "input" }
            XCTAssertGreaterThanOrEqual(inputs.count, 1, "\(driver.agent.rawValue) has no input fixture in manifest.json")
        }
    }

    func testRegisteredTestedVersionsMatchDocsAgentsTable() throws {
        let url = Self.root.appendingPathComponent("docs/agents.md")
        let text = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
        let lines = text.components(separatedBy: "\n")
        let start = try XCTUnwrap(lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "## Versions" }))
        let byDisplayName = Dictionary(uniqueKeysWithValues: Agents.all.map { ($0.displayName, $0) })
        var documented: [Agent: Set<String>] = [:]
        for line in lines[(start + 1)...] {
            if line.hasPrefix("## ") { break }
            guard line.hasPrefix("|") else { continue }
            let cells = line.split(separator: "|", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count == 2, cells[0] != "Agent", !cells[0].hasPrefix("---") else { continue }
            let driver = try XCTUnwrap(byDisplayName[cells[0]], "Unregistered agent in docs/agents.md: \(cells[0])")
            let versions = Set(cells[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
            documented[driver.agent] = versions
        }
        for driver in Agents.all {
            XCTAssertEqual(documented[driver.agent] ?? [], Set(driver.testedVersions), "docs/agents.md mismatch for \(driver.displayName)")
        }
    }
}
