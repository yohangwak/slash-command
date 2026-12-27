import Foundation

/// Kind of write submitted through `GuardedIO`.
public enum KeyKind: String, Equatable, Sendable {
    case text
    case navigate
    case commit
    case cancel
}

/// Proof of a screen observation minted only by `GuardedIO`.
public struct Witness: Equatable, Sendable {
    public let seq: UInt64
    public let state: AgentScreenState
    public let at: DispatchTime

    fileprivate init(seq: UInt64, state: AgentScreenState, at: DispatchTime) {
        self.seq = seq
        self.state = state
        self.at = at
    }
}

/// One safety-gate violation recorded by `GuardedIO`. Carries only structured labels and timing — never screen text.
public struct GateViolation: Equatable, Sendable {
    public let kind: KeyKind
    public let rule: String
    public let ageMs: Int

    public init(kind: KeyKind, rule: String, ageMs: Int) {
        self.kind = kind
        self.rule = rule
        self.ageMs = ageMs
    }

    public var logLine: String {
        "gate: \(kind.rawValue) \(rule) \(ageMs)ms"
    }
}

/// Single write-gating wrapper around `TerminalIO`.
/// In `.audit` mode (the production default) violations are recorded and reported via `onViolation` without altering behavior;
/// in `.enforce` mode violations throw before reaching the underlying terminal.
public final class GuardedIO: TerminalIO {
    public enum Mode: Equatable, Sendable {
        case audit
        case enforce
    }

    public let base: TerminalIO
    public let mode: Mode
    public let defaultGrammar: (any AgentGrammar)?
    public var trace: Trace?
    public var onViolation: ((GateViolation) -> Void)?
    public var now: () -> DispatchTime

    public private(set) var violations: [GateViolation] = []
    public private(set) var latestWitness: Witness?

    private var seq: UInt64 = 0
    private var lastReadSeq: UInt64?

    public init(base: TerminalIO,
                grammar: (any AgentGrammar)? = nil,
                mode: Mode = .audit,
                trace: Trace? = nil,
                onViolation: ((GateViolation) -> Void)? = nil,
                now: @escaping () -> DispatchTime = { .now() }) {
        self.base = base
        self.defaultGrammar = grammar
        self.mode = mode
        self.trace = trace
        self.onViolation = onViolation
        self.now = now
    }

    /// Reads the screen and classifies it with `grammar`, minting a `Witness` tied to this exact IO sequence number.
    public func observe(_ grammar: any AgentGrammar, fresh: Bool = false) -> (ScreenSnapshot, Witness)? {
        let snap = fresh ? base.freshSnapshot() : base.snapshot()
        return recordRead(snap, grammar: grammar)
    }

    private func recordRead(_ snap: ScreenSnapshot?, grammar: (any AgentGrammar)?) -> (ScreenSnapshot, Witness)? {
        seq += 1
        guard let snap else {
            lastReadSeq = nil
            latestWitness = nil
            return nil
        }
        lastReadSeq = seq
        let state = grammar?.classify(snap.lines, draft: snap.draft) ?? .unknown
        let witness = Witness(seq: seq, state: state, at: now())
        latestWitness = witness
        return (snap, witness)
    }

    private var ageBudgetMs: Int {
        max(250, 2 * max(0, base.screenLagMs))
    }

    private func checkGate(bytes: String, kind: KeyKind, witness: Witness?, expect: (AgentScreenState) -> Bool) throws {
        guard kind == .commit || kind == .cancel else { return }
        let currentNow = now()
        let ageMs: Int
        if let witness {
            let deltaNs = currentNow.uptimeNanoseconds >= witness.at.uptimeNanoseconds
                ? (currentNow.uptimeNanoseconds - witness.at.uptimeNanoseconds)
                : 0
            ageMs = Int(deltaNs / 1_000_000)
        } else {
            ageMs = -1
        }

        if kind == .commit, ageMs >= 0 {
            trace?.note("gap \(ageMs)ms")
        }

        var failedRule: String?
        if bytes.contains("\r") && bytes != "\r" {
            failedRule = "joined-enter"
        } else if let witness {
            if witness.seq != lastReadSeq || lastReadSeq != seq {
                failedRule = "stale-witness"
            } else if !expect(witness.state) {
                failedRule = "unexpected-state"
            } else if ageMs > ageBudgetMs {
                failedRule = "expired-witness"
            }
        } else {
            failedRule = "no-witness"
        }

        if let rule = failedRule {
            let violation = GateViolation(kind: kind, rule: rule, ageMs: max(0, ageMs))
            violations.append(violation)
            onViolation?(violation)
            if mode == .enforce {
                throw SlashCommandError(loc("Stopped: safety gate blocked a key before it was sent."), reason: .agentUIChanged)
            }
        }
    }

    /// Sends raw bytes through the gate, checking commit/cancel invariants against `witness`.
    public func send(_ bytes: String, kind: KeyKind, witness: Witness?, expect: (AgentScreenState) -> Bool) throws {
        try checkGate(bytes: bytes, kind: kind, witness: witness, expect: expect)
        seq += 1
        try base.type(bytes)
    }

    /// Sends a single key through the gate, preserving `press(_:)` semantics on platforms that emit key events.
    public func send(_ key: Key, kind: KeyKind, witness: Witness?, expect: (AgentScreenState) -> Bool) throws {
        try checkGate(bytes: key.bytes, kind: kind, witness: witness, expect: expect)
        seq += 1
        try base.press(key)
    }

    public func sendText(_ bytes: String) throws {
        try send(bytes, kind: .text, witness: latestWitness, expect: { _ in true })
    }

    public func sendNavigate(_ key: Key, count: Int = 1) throws {
        guard count > 0 else { return }
        seq += 1
        if count == 1 {
            try base.press(key)
        } else {
            try base.press(key, count: count)
        }
    }

    // MARK: - TerminalIO

    public func type(_ text: String) throws {
        seq += 1
        try base.type(text)
    }

    public func press(_ key: Key) throws {
        seq += 1
        try base.press(key)
    }

    public func press(_ key: Key, count: Int) throws {
        guard count > 0 else { return }
        seq += 1
        try base.press(key, count: count)
    }

    public func preflight() throws {
        try base.preflight()
    }

    public func screen() -> [String]? {
        let lines = base.screen()
        _ = recordRead(lines.map { ScreenSnapshot(lines: $0, draft: nil) }, grammar: defaultGrammar)
        return lines
    }

    public var lastFailure: String? { base.lastFailure }

    public func draft() -> String? {
        base.draft()
    }

    public func snapshot() -> ScreenSnapshot? {
        let snap = base.snapshot()
        _ = recordRead(snap, grammar: defaultGrammar)
        return snap
    }

    public var screenLagMs: Int { base.screenLagMs }
    public var nextFreshReadMs: Int { base.nextFreshReadMs }

    public func freshSnapshot() -> ScreenSnapshot? {
        let snap = base.freshSnapshot()
        _ = recordRead(snap, grammar: defaultGrammar)
        return snap
    }
}

public extension TerminalIO {
    func sendCommit(_ key: Key, witness: Witness? = nil, expect: (AgentScreenState) -> Bool = { _ in true }) throws {
        if let guarded = self as? GuardedIO {
            try guarded.send(key, kind: .commit, witness: witness ?? guarded.latestWitness, expect: expect)
        } else {
            try press(key)
        }
    }

    func sendCommit(_ bytes: String, witness: Witness? = nil, expect: (AgentScreenState) -> Bool = { _ in true }) throws {
        if let guarded = self as? GuardedIO {
            try guarded.send(bytes, kind: .commit, witness: witness ?? guarded.latestWitness, expect: expect)
        } else {
            try type(bytes)
        }
    }

    func sendCancel(_ key: Key = .escape, witness: Witness? = nil, expect: (AgentScreenState) -> Bool = { _ in true }) throws {
        if let guarded = self as? GuardedIO {
            try guarded.send(key, kind: .cancel, witness: witness ?? guarded.latestWitness, expect: expect)
        } else {
            try press(key)
        }
    }

    func sendNavigate(_ key: Key, count: Int = 1) throws {
        guard count > 0 else { return }
        if let guarded = self as? GuardedIO {
            try guarded.sendNavigate(key, count: count)
        } else if count == 1 {
            try press(key)
        } else {
            try press(key, count: count)
        }
    }

    func sendText(_ bytes: String) throws {
        if let guarded = self as? GuardedIO {
            try guarded.sendText(bytes)
        } else {
            try type(bytes)
        }
    }
}
