import XCTest
@testable import SlashCommandCore

final class Release107Tests: XCTestCase {
    // MARK: - Grok 2.0.15 `Ctrl+.:shortcuts`

    func testGrok2015CtrlDotShortcutsIdleTypingWorkingAndSpeedPicker() {
        let idle = [
            "  ╭──────────────────────────╮",
            "  │ ❯                        │",
            "  ╰────── Grok 4.7 (high) ──╯",
            "  Shift+Tab:mode  │  Ctrl+.:shortcuts      [unified]",
        ]
        XCTAssertEqual(GrokScreen.box(idle)?.label, "Grok 4.7 (high)")
        XCTAssertTrue(GrokScreen.idle(idle))

        let shortIdle = [
            "  ╭──────────────────────────╮",
            "  │ ❯                        │",
            "  ╰────── Grok 4.7 (high) ──╯",
            "  Ctrl+.:shortcuts",
        ]
        XCTAssertTrue(GrokScreen.idle(shortIdle))

        let typing = [
            "  ╭────────────────────────────────────╮",
            "  │ ❯ /model grok-4.7 medium           │",
            "  ╰────────────────────────────────────╯",
            "  Enter:send  │  Opt+Enter:newline  │  Shift+Tab:mode  │  Ctrl+.:shortcuts",
        ]
        XCTAssertEqual(GrokScreen.draft(typing), "/model grok-4.7 medium")
        XCTAssertFalse(GrokScreen.idle(typing))

        let working = [
            "  ╭──────────────────────────╮",
            "  │ ❯                        │",
            "  ╰────── Grok 4.7 (high) ──╯",
            "  Shift+Tab:mode  │  Ctrl+c:cancel  │  Ctrl+.:shortcuts",
        ]
        XCTAssertNotNil(GrokScreen.box(working))
        XCTAssertFalse(GrokScreen.idle(working))

        let speedPicker = [
            "  ──────────────────────────────",
            "  ❯ Standard (active)",
            "    Fast",
            "  ──────────────────────────────",
            "  ╭────────────────────────────────────╮",
            "  │ ❯ /model grok-4.7 medium           │",
            "  ╰────────────────────────────────────╯",
            "  Enter:send  │  Opt+Enter:newline  │  Shift+Tab:mode  │  Ctrl+.:shortcuts",
        ]
        XCTAssertEqual(GrokScreen.speedPicker(speedPicker)?.cursor, "Standard")

        // Unknown shortcut hints remain rejected.
        let unknown = [
            "  ╭──────────────────────────╮",
            "  │ ❯                        │",
            "  ╰────── Grok 4.7 (high) ──╯",
            "  Shift+Tab:mode  │  Ctrl+q:shortcuts      [unified]",
        ]
        XCTAssertNil(GrokScreen.box(unknown))
        XCTAssertFalse(GrokScreen.idle(unknown))
    }

    // MARK: - Ghostty AX cache tracking

    #if os(macOS)
    func testGhosttyScreenCacheTrackingAndRemainingMs() {
        let ns: (Int) -> UInt64 = { UInt64($0) * 1_000_000 }
        let a = ["line 1", "line 2"]
        let b = ["line 1", "changed"]

        // First read sets timestamp and baseline lines.
        let r0 = GhosttyScreen.recordRead(nowNs: ns(1000), lines: a, lastFetchNs: nil, lastLines: nil)
        XCTAssertEqual(r0.0, ns(1000))
        XCTAssertEqual(r0.1, a)

        // Identical text well inside the 500 ms AX cache window keeps the original timestamp.
        let r1 = GhosttyScreen.recordRead(nowNs: ns(1449), lines: a, lastFetchNs: r0.0, lastLines: r0.1)
        XCTAssertEqual(r1.0, ns(1000))
        XCTAssertEqual(GhosttyScreen.remainingCacheMs(nowNs: ns(1449), lastFetchNs: r1.0), 71)

        // At/past cacheHitWindowMs (450 ms), even identical text refreshes the timestamp conservatively.
        let r2 = GhosttyScreen.recordRead(nowNs: ns(1450), lines: a, lastFetchNs: r0.0, lastLines: r0.1)
        XCTAssertEqual(r2.0, ns(1450))

        // Different text refreshes the timestamp immediately even inside the hit window.
        let r3 = GhosttyScreen.recordRead(nowNs: ns(1100), lines: b, lastFetchNs: r0.0, lastLines: r0.1)
        XCTAssertEqual(r3.0, ns(1100))
        XCTAssertEqual(r3.1, b)

        // Failed read (`nil`) updates timestamp conservatively and clears cached lines.
        let r4 = GhosttyScreen.recordRead(nowNs: ns(1200), lines: nil, lastFetchNs: r0.0, lastLines: r0.1)
        XCTAssertEqual(r4.0, ns(1200))
        XCTAssertNil(r4.1)

        // remainingCacheMs bounds.
        XCTAssertEqual(GhosttyScreen.remainingCacheMs(nowNs: ns(1000), lastFetchNs: ns(1000)), GhosttyScreen.cacheMs)
        XCTAssertEqual(GhosttyScreen.remainingCacheMs(nowNs: ns(1520), lastFetchNs: ns(1000)), 0)
        XCTAssertEqual(GhosttyScreen.remainingCacheMs(nowNs: ns(1800), lastFetchNs: ns(1000)), 0)
        XCTAssertEqual(GhosttyScreen.remainingCacheMs(nowNs: ns(1000), lastFetchNs: nil), 0)
    }

    func testGhosttyScreenCollectTextAreasStopsOnCyclesAppRolesAndNodeBudget() {
        // 1. Self-referential AXApplication cycle returns immediately without looping.
        var visits = 0
        let cyclic = GhosttyScreen.collectTextAreas(
            from: 0,
            role: { (_: Int) -> String? in visits += 1; return "AXApplication" },
            children: { (_: Int) -> [Int] in [0, 0, 0] },
            equals: ==
        )
        XCTAssertEqual(cyclic, [])
        XCTAssertEqual(visits, 1, "AXApplication node should be skipped immediately without walking children")

        // 2. Cyclic AXGroup still finds genuine AXTextArea once without infinite recursion.
        let roles = [0: "AXWindow", 1: "AXGroup", 2: "AXTextArea", 3: "AXMenuBar", 4: "AXTextArea"]
        let tree = [0: [1, 3], 1: [0, 1, 2], 3: [4]]
        let found = GhosttyScreen.collectTextAreas(
            from: 0,
            role: { (id: Int) -> String? in roles[id] },
            children: { (id: Int) -> [Int] in tree[id] ?? [] },
            equals: ==
        )
        XCTAssertEqual(found, [2], "should find the text area inside AXGroup while ignoring cycles and AXMenuBar")

        // 3. Node budget fails closed (returns nil) on wide trees so a truncated walk never picks an unfocused pane.
        var wideVisits = 0
        let truncated = GhosttyScreen.collectTextAreas(
            from: 0,
            maxNodes: 10,
            role: { (_: Int) -> String? in wideVisits += 1; return "AXGroup" },
            children: { (id: Int) -> [Int] in [id * 2 + 1, id * 2 + 2] },
            equals: ==
        )
        XCTAssertNil(truncated, "exhausting the node budget must fail closed rather than returning a partial pane list")
        XCTAssertEqual(wideVisits, 10)

        // 4. Shared node first reached at maxDepth is still expanded when reached later at a shallower depth.
        let dagRoles = [0: "AXWindow", 1: "AXGroup", 2: "AXGroup", 3: "AXGroup", 4: "AXTextArea"]
        let dagTree = [0: [1, 3], 1: [2], 2: [3], 3: [4]]
        let dagFound = GhosttyScreen.collectTextAreas(
            from: 0,
            maxDepth: 3,
            role: { (id: Int) -> String? in dagRoles[id] },
            children: { (id: Int) -> [Int] in dagTree[id] ?? [] },
            equals: ==
        )
        XCTAssertEqual(dagFound, [4], "node 3 seen at depth 3 via 0->1->2->3 (not expanded) must still expand via 0->3 at depth 1")
    }
    #endif

    // MARK: - Runner lag-aware polling and fresh-read deduplication

    private final class MockLagIO: TerminalIO {
        var screenLagMs: Int
        var nextFreshReadMsValue: Int
        var nextFreshReadMs: Int { nextFreshReadMsValue }
        var currentScreen: [String]
        var screenCalls = 0
        var freshCalls = 0
        var onScreen: ((Int) -> Void)?

        init(screen: [String], lagMs: Int = 520, nextFreshReadMs: Int = 0) {
            self.currentScreen = screen
            self.screenLagMs = lagMs
            self.nextFreshReadMsValue = nextFreshReadMs
        }

        func type(_ text: String) throws {}
        func press(_ key: Key) throws {}
        func screen() -> [String]? {
            screenCalls += 1
            onScreen?(screenCalls)
            return currentScreen
        }
        func freshSnapshot() -> ScreenSnapshot? {
            freshCalls += 1
            return snapshot()
        }
    }

    func testRunnerSkipsRedundantFreshReadWhenWaitForStampAlreadyReadFreshScreen() throws {
        let rule = String(repeating: "─", count: 40)
        let before = [rule, "❯ ", rule, "  ? for shortcuts"]
        let after = [
            "❯ /model opus",
            "  ⎿  Set model to Opus 5.5 and saved as your default for new sessions",
            rule,
            "❯ ",
            rule,
            "  ? for shortcuts",
        ]
        let io = MockLagIO(screen: before, lagMs: 520)
        // First screen() is `.arm`; second is waitForStamp after 520ms (returns the updated screen).
        io.onScreen = { call in
            if call >= 2 { io.currentScreen = after }
        }
        let steps: [Step] = [
            .arm,
            .expectResult(prefix: "Set model to", command: "/model", timeoutMs: 2000, failure: "no reply"),
            .expectInput(agent: .claude, fresh: true, timeoutMs: 2000, abort: [], failure: "no input"),
        ]
        let runner = Runner(io: io, sleep: { _ in }, stamp: { 100 }, initial: ScreenSnapshot(lines: before, draft: nil))
        let confirmations = try runner.run(steps)
        XCTAssertEqual(confirmations, ["Set model to Opus 5.5 and saved as your default for new sessions"])
        XCTAssertEqual(io.freshCalls, 0, "waitForStamp already confirmed the result on a fresh screen; expectInput should not wait another cache cycle")
    }

    func testRunnerKeepsFreshReadWhenAnotherStepRunsBetweenExpectResultAndExpectInput() throws {
        let rule = String(repeating: "─", count: 40)
        let before = [rule, "❯ ", rule, "  ? for shortcuts"]
        let after = [
            "❯ /model opus",
            "  ⎿  Set model to Opus 5.5 and saved as your default for new sessions",
            rule,
            "❯ ",
            rule,
            "  ? for shortcuts",
        ]
        let io = MockLagIO(screen: before, lagMs: 520)
        io.onScreen = { call in
            if call >= 2 { io.currentScreen = after }
        }
        let steps: [Step] = [
            .arm,
            .expectResult(prefix: "Set model to", command: "/model", timeoutMs: 2000, failure: "no reply"),
            .closePicker,
            .expectInput(agent: .claude, fresh: true, timeoutMs: 2000, abort: [], failure: "no input"),
        ]
        let runner = Runner(io: io, sleep: { _ in }, stamp: { 100 }, initial: ScreenSnapshot(lines: before, draft: nil))
        _ = try runner.run(steps)
        XCTAssertEqual(io.freshCalls, 1, "an intervening step (.closePicker) must clear screenIsFresh so explicit fresh: true still waits")
    }

    func testRunnerStillDoesFreshReadWhenWaitForStampPassedByFileStampOnly() throws {
        let rule = String(repeating: "─", count: 40)
        let before = [rule, "❯ ", rule, "  ? for shortcuts"]
        let after = [
            "❯ /model sonnet",
            "  ⎿  Set model to Sonnet 5.5 and saved as your default for new sessions",
            rule,
            "❯ ",
            rule,
            "  ? for shortcuts",
        ]
        let io = MockLagIO(screen: before, lagMs: 520)
        var stampValue: Int64 = 100
        var stampChecks = 0
        let steps: [Step] = [
            .arm,
            .expectResult(prefix: "Set model to", command: "/model", timeoutMs: 2000, failure: "no reply"),
            .expectInput(agent: .claude, fresh: true, timeoutMs: 2000, abort: [], failure: "no input"),
        ]
        let runner = Runner(io: io, sleep: { _ in }, stamp: {
            stampChecks += 1
            if stampChecks >= 2 {
                stampValue = 200
                io.currentScreen = after
            }
            return stampValue
        }, initial: ScreenSnapshot(lines: before, draft: nil))
        let confirmations = try runner.run(steps)
        XCTAssertEqual(confirmations, ["Set model to Sonnet 5.5 and saved as your default for new sessions"])
        XCTAssertEqual(io.freshCalls, 2, "expectInput(fresh: true) and the final unseen check must still call freshSnapshot when waitForStamp passed by file mtime")
    }

    func testRunnerPollUsesNextFreshReadMsAndClampsToTimeout() throws {
        let io = MockLagIO(screen: ["waiting…"], lagMs: 520, nextFreshReadMs: 400)
        io.onScreen = { call in
            if call >= 2 {
                io.currentScreen = ["ready now"]
                io.nextFreshReadMsValue = 0
            }
        }
        var sleeps: [Int] = []
        let runner = Runner(io: io, sleep: { sleeps.append($0) })
        try runner.run([
            .expect(needle: "ready now", bottom: nil, timeoutMs: 1000, abort: [], failure: "timed out"),
        ])
        XCTAssertEqual(io.screenCalls, 2, "should sleep once until cache expiry instead of polling every 30ms")
        XCTAssertEqual(sleeps, [400])

        // Timeout clamping: when timeoutMs < nextFreshReadMs, sleep is clamped so timeout is not exceeded.
        let slowIO = MockLagIO(screen: ["never"], lagMs: 520, nextFreshReadMs: 400)
        var clampedSleeps: [Int] = []
        let slowRunner = Runner(io: slowIO, sleep: { clampedSleeps.append($0) })
        XCTAssertThrowsError(try slowRunner.run([
            .expect(needle: "ready now", bottom: nil, timeoutMs: 150, abort: [], failure: "timed out"),
        ]))
        XCTAssertEqual(clampedSleeps, [150])
    }
}
