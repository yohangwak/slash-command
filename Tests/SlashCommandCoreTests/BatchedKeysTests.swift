import XCTest
@testable import SlashCommandCore

/// Imitates a console that turns text into key events one UTF-16 unit at a time (Windows): the bytes of an arrow typed as text
/// arrive as a bare Esc and two characters, and only `press` sends a real arrow key. Each write is one chunk.
final class ConsoleLikeIO: TerminalIO {
    enum Event: Equatable { case key(Key), char(UInt16) }
    let picker: FakePicker
    private(set) var chunks: [[Event]] = []
    var runError: String?
    init(_ picker: FakePicker) { self.picker = picker }

    func type(_ text: String) throws {
        chunks.append(text.utf16.map { .char($0) })
        // Every Esc is its own key event; the characters between them reach the agent as they are.
        var run = ""
        for character in text {
            if character == "\u{1B}" {
                if !run.isEmpty { try picker.type(run); run = "" }
                try picker.type("\u{1B}")
            } else { run.append(character) }
        }
        if !run.isEmpty { try picker.type(run) }
    }
    func press(_ key: Key) throws {
        chunks.append([.key(key)])
        try picker.type(key.bytes)
    }
    func press(_ key: Key, count: Int) throws {
        guard count > 0 else { return }
        chunks.append(Array(repeating: .key(key), count: count))
        try picker.type(String(repeating: key.bytes, count: count))
    }
    func screen() -> [String]? { picker.screen() }

    var bareEscapes: Int { chunks.joined().filter { $0 == .char(27) }.count }
    var arrowChunks: [[Event]] { chunks.filter { $0.contains { $0 == .key(.up) || $0 == .key(.down) } } }
}

final class BatchedKeysTests: KoreanMessagesTestCase {
    private func moves(_ label: String, from current: String, traced: Bool, lagging: Bool = false) throws -> (ConsoleLikeIO, FakePicker, Trace?) {
        let picker = FakePicker()
        picker.current = current
        let console = ConsoleLikeIO(picker)
        let trace = traced ? Trace() : nil
        var io: TerminalIO = console
        if let trace { io = TracingIO(base: io, trace: trace) }
        if lagging { io = LaggingIO(base: io, lagMs: 0) }
        // A failure of the run itself is also what the assertions below are about, so it is recorded, not thrown.
        do { _ = try Runner(io: io, sleep: { _ in }).run(Plans.codex(modelIndex: 1, displayName: "GPT-Sol", effortLabel: label)) }
        catch { console.runError = String(describing: error) }
        return (console, picker, trace)
    }

    func testTwoAndThreeStepMovesSendOneChunkOfRealKeysAndNoBareEsc() throws {
        for (label, from, steps, key) in [("Medium", "high", 1, Key.up), ("Low", "high", 2, .up), ("Extra high", "low", 3, .down)] {
            for traced in [false, true] {
                let (console, picker, _) = try moves(label, from: from, traced: traced)
                let name = "\(label) traced=\(traced)"
                XCTAssertNil(console.runError, name)
                XCTAssertEqual(picker.chosen, label.lowercased(), name)
                XCTAssertEqual(console.bareEscapes, 0, name)
                XCTAssertEqual(console.arrowChunks, [Array(repeating: .key(key), count: steps)], name)
            }
        }
    }

    func testTheTracedWrapperForwardsTheBatchAndRecordsIt() throws {
        let (console, _, trace) = try moves("Extra high", from: "low", traced: true)
        XCTAssertEqual(console.arrowChunks.count, 1)
        XCTAssertTrue(try XCTUnwrap(trace).report.contains("key(down) x3"), trace?.report ?? "")
    }

    func testTheLaggingWrapperForwardsTheBatch() throws {
        for traced in [false, true] {
            let (console, picker, _) = try moves("Extra high", from: "low", traced: traced, lagging: true)
            XCTAssertNil(console.runError)
            XCTAssertEqual(picker.chosen, "extra high")
            XCTAssertEqual(console.bareEscapes, 0)
            XCTAssertEqual(console.arrowChunks, [Array(repeating: .key(.down), count: 3)])
        }
    }

    func testTracedAndUntracedLandOnTheSameKeys() throws {
        let plain = try moves("Extra high", from: "low", traced: false).0
        let traced = try moves("Extra high", from: "low", traced: true).0
        XCTAssertEqual(plain.chunks, traced.chunks)
    }

    /// A terminal that sends the bytes as they are (Ghostty, iTerm2, Orca, tmux) is unchanged: one write of the repeated bytes.
    func testATerminalWithoutKeyEventsStillGetsTheRepeatedBytesInOneWrite() throws {
        let picker = FakePicker()
        picker.current = "low"
        _ = try Runner(io: picker, sleep: { _ in }).run(Plans.codex(modelIndex: 1, displayName: "GPT-Sol", effortLabel: "Extra high"))
        XCTAssertTrue(picker.sent.contains(String(repeating: Key.down.bytes, count: 3)), "\(picker.sent)")
        XCTAssertEqual(picker.chosen, "extra high")
    }
}
