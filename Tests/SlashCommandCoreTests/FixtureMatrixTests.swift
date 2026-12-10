#if os(macOS)
import XCTest
@testable import SlashCommandCore

/// What every screen sample in `Fixtures` is, as a person judged it from its content (not from what the readers say). `Fixtures/manifest.json` has one entry per sample.
struct FixtureEntry: Decodable, Equatable {
    let file: String
    /// claude | codex | grok | antigravity | opencode, or `none` for a screen no agent draws (a shell, an editor, a pager).
    let agent: String
    /// The version when the file name encodes it, `synthetic` for a screen made for the tests, otherwise `unknown`.
    let version: String
    /// input | working | picker | confirm | foreign | other
    let state: String

    var name: String { String(file.dropLast(".json".count)) }
}

enum FixtureLibrary {
    static var directory: URL {
        get throws { try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil)) }
    }

    static func manifest() throws -> [FixtureEntry] {
        try JSONDecoder().decode([FixtureEntry].self, from: Data(contentsOf: directory.appendingPathComponent("manifest.json")))
    }

    static func screen(_ file: String) throws -> [String] {
        struct Fixture: Decodable { let tail: [String] }
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: directory.appendingPathComponent(file))).tail
    }

    /// Every screen sample file in the folder: the JSON files except the manifest and the WezTerm process listings (they are not screens).
    static func screenFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".json") && $0 != "manifest.json" && !$0.hasPrefix("windows-wezterm-") }
            .sorted()
    }
}

final class FixtureMatrixTests: XCTestCase {
    static let agents = ["claude", "codex", "grok", "antigravity", "opencode"]
    static let states = ["input", "working", "picker", "confirm", "foreign", "other"]

    /// Cells (`<fixture> × <agent>`) where an agent's reader says its input box is visible although the manifest says it is not.
    /// Each one is kept strict: it is a finding, not a label to change.
    static let knownBreaks: [String: String] = [
        "codex-38-slash-model x codex": "found by fixture matrix: Codex's composer with `/model` typed and its command popup open (manifest state `other`) is read as a visible input box",
    ]

    func testManifestListsEveryFixtureFileOnce() throws {
        let listed = try FixtureLibrary.manifest().map(\.file)
        let files = try FixtureLibrary.screenFiles()
        XCTAssertEqual(Set(listed).count, listed.count, "A fixture is listed twice")
        XCTAssertEqual(Set(listed).subtracting(files).sorted(), [], "Listed in the manifest but not in the folder")
        XCTAssertEqual(Set(files).subtracting(listed).sorted(), [], "In the folder but not in the manifest")
        XCTAssertGreaterThanOrEqual(files.count, 68, "65 samples from real sessions and 3 synthetic ones")
    }

    func testManifestValuesAreFromTheAllowedSets() throws {
        for entry in try FixtureLibrary.manifest() {
            XCTAssertTrue(FixtureMatrixTests.agents.contains(entry.agent) || entry.agent == "none", "\(entry.file) agent")
            XCTAssertTrue(FixtureMatrixTests.states.contains(entry.state), "\(entry.file) state")
            XCTAssertFalse(entry.version.isEmpty, "\(entry.file) version")
            XCTAssertEqual(entry.version == "synthetic", entry.agent == "none", "\(entry.file): only the synthetic screens belong to no agent")
        }
    }

    func testEveryAgentNeedsItsOwnScreenForItsInputBoxToBeVisible() throws {
        var cells = 0
        for entry in try FixtureLibrary.manifest() {
            let screen = try FixtureLibrary.screen(entry.file)
            for agent in Agent.allCases {
                cells += 1
                let visible = Readiness.inputVisible(agent: agent, screen: screen)
                let allowed = entry.agent == agent.rawValue && ["input", "working"].contains(entry.state)
                let cell = "\(entry.name) x \(agent.rawValue)"
                let message = "inputVisible is true for \(cell) (manifest: \(entry.agent) \(entry.state))"
                if let reason = FixtureMatrixTests.knownBreaks[cell] {
                    let options = XCTExpectedFailure.Options()
                    options.isStrict = true
                    XCTExpectFailure(reason, options: options) { XCTAssertFalse(visible && !allowed, message) }
                } else {
                    XCTAssertFalse(visible && !allowed, message)
                }
            }
        }
        XCTAssertEqual(cells, try FixtureLibrary.manifest().count * Agent.allCases.count)
    }

    /// The positive side: an input box that the manifest says is there is seen by its own agent's reader in most samples. Not every one
    /// (a typed command with its popup open, a draft, a narrow window), so this only guards against a reader that has stopped seeing any.
    func testEachAgentSeesItsOwnPlainInputBox() throws {
        let plain = ["claude-idle", "codex-idle", "grok-idle", "agy-idle", "oc-idle"]
        let byName = Dictionary(uniqueKeysWithValues: try FixtureLibrary.manifest().map { ($0.name, $0) })
        for name in plain {
            let entry = try XCTUnwrap(byName[name], name)
            let agent = try XCTUnwrap(Agent(rawValue: entry.agent), name)
            XCTAssertTrue(Readiness.inputVisible(agent: agent, screen: try FixtureLibrary.screen(entry.file)), name)
        }
    }
}
#endif
