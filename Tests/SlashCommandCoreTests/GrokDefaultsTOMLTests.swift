import XCTest
@testable import SlashCommandCore

/// `GrokDefaults.restoring` reads `~/.grok/config.toml` statement by statement: line endings, comments after a header,
/// multi-line strings and arrays must not move the two keys it puts back, and forms it does not handle are refused.
final class GrokDefaultsTOMLTests: XCTestCase {
    private func restoring(_ current: String, _ before: String) -> String? {
        GrokDefaults.restoring(current: current, from: before)
    }

    // MARK: Line endings

    func testCRLFFileIsRestoredByteForByte() {
        let before = "[ui]\r\nyolo = false\r\n\r\n[models]\r\ndefault = \"grok-4.6\"\r\ndefault_reasoning_effort = \"low\"\r\n"
        let after = "[ui]\r\nyolo = false\r\n\r\n[models]\r\ndefault = \"grok-4.7[fast=false]\"\r\ndefault_reasoning_effort = \"xhigh\"\r\n"
        XCTAssertEqual(restoring(after, before), before)
    }

    func testCRLFAppendedTableIsRemoved() {
        let before = "[cli]\r\ninstaller = \"internal\"\r\n"
        let after = before + "\r\n[models]\r\ndefault = \"grok-4.7\"\r\ndefault_reasoning_effort = \"xhigh\"\r\n"
        XCTAssertEqual(restoring(after, before), before)
    }

    func testLinesPutBackTakeTheCurrentFilesLineEnding() {
        // The file was LF before the switch and CRLF now (rewritten by an editor): the keys put back are CRLF too.
        let before = "[models]\ndefault = \"a\"\n"
        let after = "[models]\r\nother = 1\r\ndefault = \"b\"\r\n"
        XCTAssertEqual(restoring(after, before), "[models]\r\nother = 1\r\ndefault = \"a\"\r\n")
    }

    // A table that runs to the end of a file without a final newline: the file ends as it did before the switch, and never
    // with a lone `\r` whose `\n` went with a removed line.

    func testUnterminatedFileTakesTheEndingItHadBeforeWhenKeysArePutBack() {
        XCTAssertEqual(restoring("[models]\r\nother = 1", "[models]\r\ndefault = \"a\"\r\n"),
                       "[models]\r\nother = 1\r\ndefault = \"a\"\r\n")
        XCTAssertEqual(restoring("[models]\r\nother = 1\r\ndefault = \"b\"", "[models]\r\nother = 1\r\ndefault = \"a\""),
                       "[models]\r\nother = 1\r\ndefault = \"a\"")
    }

    func testRemovedAppendedTableLeavesNoLoneCarriageReturn() {
        for before in ["[ui]\r\nyolo = false", "[ui]\r\nyolo = false\r\n", "[ui]\nyolo = false", "[ui]\r\nyolo = false\r\n\r\n"] {
            let crlf = before.unicodeScalars.contains("\r")
            let appended = before + (crlf ? "\r\n[models]\r\ndefault = \"x\"" : "\n[models]\ndefault = \"x\"")
            XCTAssertEqual(restoring(appended, before), before, appended.debugDescription)
        }
        XCTAssertEqual(restoring("[models]\r\ndefault = \"x\"", ""), "", "A table Grok created in a new file goes away whole")
    }

    func testRemovedLastKeyLeavesNoLoneCarriageReturn() {
        let current = "[models]\r\nother = 1\r\ndefault = \"x\""
        XCTAssertEqual(restoring(current, "[models]\r\nother = 1\r\n"), "[models]\r\nother = 1\r\n")
        XCTAssertEqual(restoring(current, "[models]\r\nother = 1"), "[models]\r\nother = 1")
        XCTAssertEqual(restoring("[models]\r\ndefault = \"x\"", "[models]\r\n"), "[models]\r\n", "The table existed before, empty")
    }

    func testUnterminatedFileIsRestoredOnDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grok-\(UUID().uuidString).toml")
        defer { try? FileManager.default.removeItem(at: url) }
        let before = "[ui]\r\nyolo = false"
        try (before + "\r\n\r\n[models]\r\ndefault = \"x\"").write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(GrokDefaults(url: url).restore(to: before), .restored)
        XCTAssertEqual(try Data(contentsOf: url), Data(before.utf8))
    }

    func testByteOrderMarkIsKept() {
        let before = "\u{FEFF}[models]\ndefault = \"a\"\n"
        let after = "\u{FEFF}[models]\ndefault = \"b\"\n"
        XCTAssertEqual(restoring(after, before), before)
    }

    func testLinesSplitOnLineFeedScalarsOnEveryPlatform() {
        // Windows' Foundation did not split "\r\n" with `components(separatedBy: "\n")` (one character): count and round-trip bytes.
        let cases: [(String, Int)] = [("a\r\nb", 2), ("a\r\n", 2), ("\r\n", 2), ("", 1), ("a\rb\n", 2), ("a\r", 1), ("a\n\r\nb\r\n\r\n", 5)]
        for (text, count) in cases {
            let lines = GrokDefaults.lines(of: text)
            XCTAssertEqual(lines.count, count, text.debugDescription)
            XCTAssertEqual(Data(GrokDefaults.joined(lines).utf8), Data(text.utf8), text.debugDescription)
        }
        XCTAssertEqual(GrokDefaults.lines(of: "x = 1\r\ny\r"), [.init(text: "x = 1", cr: true), .init(text: "y", cr: true)])
        XCTAssertEqual(GrokDefaults.lines(of: "a\rb\n"), [.init(text: "a\rb", cr: false), .init(text: "", cr: false)], "A CR inside a line stays")
    }

    // MARK: Comments

    func testHeaderWithCommentIsTheModelsTable() {
        let before = "[models] # written by grok\ndefault = \"a\"\ndefault_reasoning_effort = \"low\"\n\n[ui] # display\nyolo = false\n"
        let after = "[models] # written by grok\ndefault = \"b\"\ndefault_reasoning_effort = \"high\"\n\n[ui] # display\nyolo = true\n"
        XCTAssertEqual(restoring(after, before), "[models] # written by grok\ndefault = \"a\"\ndefault_reasoning_effort = \"low\"\n\n[ui] # display\nyolo = true\n")
    }

    func testSpacedAndQuotedHeaderAndKey() {
        let before = "[ \"models\" ]\n\"default\" = \"a\"\n"
        let after = "[ \"models\" ]\n\"default\" = \"b\"\n"
        XCTAssertEqual(restoring(after, before), before)
    }

    func testCommentAfterTheValueIsKeptWithTheKey() {
        let before = "[models]\ndefault = \"a\" # mine\n"
        let after = "[models]\ndefault = \"b\"\n"
        XCTAssertEqual(restoring(after, before), before)
    }

    // MARK: Multi-line strings and arrays

    func testHeaderAndKeyInsideAMultiLineBasicStringAreText() {
        let prompt = "[prompts]\nsystem = \"\"\"\n[models]\ndefault = \"not a key\"\n\\\"\"\" still text\n\"\"\"\n\n"
        let before = prompt + "[models]\ndefault = \"a\"\n"
        let after = prompt + "[models]\ndefault = \"b\"\n"
        XCTAssertEqual(restoring(after, before), before)
    }

    func testHeaderAndKeyInsideAMultiLineLiteralStringAreText() {
        let note = "[models]\nnote = '''\n[ui]\ndefault = \"keep me\"\n'''\n"
        let before = note + "default = \"a\"\n"
        let after = note + "default = \"b\"\n"
        XCTAssertEqual(restoring(after, before), before, "`[ui]` inside the string does not end the table")
    }

    func testMultiLineValueOfAKeyIsMovedWhole() {
        let before = "[models]\ndefault = \"a\"\ndefault_reasoning_effort = \"\"\"\nlow\"\"\"\n"
        let after = "[models]\ndefault_reasoning_effort = \"\"\"\nhigh\n\"\"\"\ndefault = \"b\"\nother = [\n  \"x\", # default = \"no\"\n  { default = \"no\" },\n]\n"
        XCTAssertEqual(restoring(after, before),
                       "[models]\nother = [\n  \"x\", # default = \"no\"\n  { default = \"no\" },\n]\ndefault = \"a\"\ndefault_reasoning_effort = \"\"\"\nlow\"\"\"\n")
    }

    func testQuotesBeforeTheClosingDelimiterBelongToTheString() {
        let before = "[models]\nnote = \"\"\"a\"\"\"\"\"\ndefault = \"a\"\n"
        let after = "[models]\nnote = \"\"\"a\"\"\"\"\"\ndefault = \"b\"\n"
        XCTAssertEqual(restoring(after, before), before)
    }

    // MARK: Refused forms

    func testFormsThatAreNotTheModelsTableAreRefused() {
        let before = "[models]\ndefault = \"a\"\n"
        let refused = [
            "models.default = \"b\"\n",
            "models = { default = \"b\" }\n",
            "[models]\ndefault = \"b\"\n[models.default]\nx = 1\n",
            "[models]\ndefault = \"b\"\n[models]\nother = 1\n",
            "[[models]]\ndefault = \"b\"\n",
            "[models]\ndefault.fast = true\n",
            "[models]\n\"def\\u0061ult\" = \"b\"\n",
        ]
        for after in refused {
            XCTAssertNil(restoring(after, before), after)
            XCTAssertNil(restoring(before, after), "Also refused as the file before the switch: \(after)")
        }
    }

    func testTextThatCannotBeSplitIsRefused() {
        let before = "[models]\ndefault = \"a\"\n"
        let broken = [
            "[models]\ndefault = \"\"\"\nnever closed\n",
            "[models]\ndefault = \"never closed\n",
            "[models]\nlist = [\n  1,\n",
            "[models\ndefault = \"b\"\n",
            "[models] trailing\ndefault = \"b\"\n",
            "[models]\ndefault =\n",
            "[models]\n= \"b\"\n",
        ]
        for after in broken { XCTAssertNil(restoring(after, before), after) }
    }

    func testOtherTablesAndKeysWithTheSameNameAreLeftAlone() {
        let before = "[models]\ndefault = \"a\"\n"
        let after = "[models.extra]\ndefault = \"other table\"\n\n[models]\ndefault = \"b\"\n\n[ui]\ndefault = \"ui\"\n"
        XCTAssertEqual(restoring(after, before), "[models.extra]\ndefault = \"other table\"\n\n[models]\ndefault = \"a\"\n\n[ui]\ndefault = \"ui\"\n")
    }

    func testRefusedFileIsNotWritten() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grok-\(UUID().uuidString).toml")
        defer { try? FileManager.default.removeItem(at: url) }
        let current = "[models]\ndefault = \"\"\"\nunterminated\n"
        try current.write(to: url, atomically: true, encoding: .utf8)
        guard case .failed = GrokDefaults(url: url).restore(to: "[models]\ndefault = \"a\"\n") else {
            return XCTFail("A file the app cannot split is reported, not rewritten")
        }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), current)
    }

    // MARK: Refused before anything is sent

    func testUnsupportedFileIsRefusedBeforeSwitching() throws {
        let refused = ["[models]\r\ndefault = \"\"\"\r\nnever closed\r\n", "models.default = \"a\"\r\n"]
        for text in refused {
            XCTAssertThrowsError(try DefaultsFile.refuseIfUnreadable(.content(Data(text.utf8)), name: "grok"), text.debugDescription) {
                XCTAssertTrue(($0 as? SlashCommandError)?.message.contains(loc("The Grok settings file is in a form the app does not edit")) == true, "\($0)")
            }
        }
        XCTAssertThrowsError(try DefaultsFile.refuseIfUnreadable(.content(Data([0xFF, 0xFE, 0x00])), name: "grok"))
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "grok-config-before", withExtension: "toml", subdirectory: "Fixtures"))
        // CRLF built from scalars, so a checkout that already has CRLF does not become "\r\r\n".
        var crlf = ""
        for scalar in try String(contentsOf: fixture, encoding: .utf8).unicodeScalars where scalar != "\r" {
            if scalar == "\n" { crlf.unicodeScalars.append("\r") }
            crlf.unicodeScalars.append(scalar)
        }
        for text in [try String(contentsOf: fixture, encoding: .utf8), crlf, "[models]\r\ndefault = \"a\"\r\n", ""] {
            XCTAssertNoThrow(try DefaultsFile.refuseIfUnreadable(.content(Data(text.utf8)), name: "grok"), text.debugDescription)
        }
        XCTAssertNoThrow(try DefaultsFile.refuseIfUnreadable(.absent, name: "grok"))
    }

    func testDriverSendsNothingWhenTheFileCannotBeRestored() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grok-\(UUID().uuidString).toml")
        defer { try? FileManager.default.removeItem(at: url) }
        let text = "models = { default = \"a\" }\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
        let io = FakeIO()
        io.screens = [["anything"]]
        let models = GrokModels(models: [.init(id: "grok-4.7", name: "Grok 4.7", efforts: ["high"])])
        let driver = GrokDriver(io: io, sleep: { _ in }, models: models, defaults: GrokDefaults(url: url), keepDefaults: true)
        XCTAssertThrowsError(try driver.apply(AgentPreset(model: "grok-4.7", effort: "high")))
        XCTAssertEqual(io.sent, [], "Nothing typed")
        XCTAssertEqual(io.readCount, 0, "Refused before the screen is even read")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), text)
        let off = GrokDriver(io: io, sleep: { _ in }, models: models, defaults: GrokDefaults(url: url), keepDefaults: false)
        XCTAssertThrowsError(try off.apply(AgentPreset(model: "grok-4.7", effort: "high")))
        XCTAssertGreaterThan(io.readCount, 0, "With keepDefaults off the file is not checked")
    }

    func testCRLFFileIsRestoredOnDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grok-\(UUID().uuidString).toml")
        defer { try? FileManager.default.removeItem(at: url) }
        let before = "[models] # grok\r\ndefault = \"a\"\r\n"
        try "[models] # grok\r\ndefault = \"b\"\r\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(GrokDefaults(url: url).restore(to: before), .restored)
        XCTAssertEqual(try Data(contentsOf: url), Data(before.utf8))
    }
}
