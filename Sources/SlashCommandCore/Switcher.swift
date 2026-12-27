import Foundation

public struct SwitchResult: Equatable, Sendable {
    public enum Disposition: String, Equatable, Sendable {
        case switched
        case switchedWithWarning
    }

    public let target: Target
    public let slotName: String
    public let preset: AgentPreset
    /// The reason the default could not be put back. The switch itself succeeded.
    public let warning: String?
    /// The result the agent showed on screen (e.g. "Set model to Sonnet 5.5"): a confirmation that it changed, not just that we sent it.
    public let confirmations: [String]
    /// The defaults file as it was before the switch (absent, its content, or unreadable), when a late write of the default must be checked once more (`Switcher.verifyRestore`).
    public let pendingRestore: DefaultsSnapshot?
    var chatOutcome: OrcaChatDriver.Outcome? = nil

    public var disposition: Disposition {
        (warning != nil || effortNote != nil) ? .switchedWithWarning : .switched
    }

    public func withWarning(_ warning: String) -> SwitchResult {
        SwitchResult(target: target, slotName: slotName, preset: preset, warning: warning,
                     confirmations: confirmations, pendingRestore: nil, chatOutcome: chatOutcome)
    }

    /// The notification title, from the agent's confirmation or the preset's values.
    public var summary: String {
        if let chatOutcome { return chatOutcome.summary }
        var (model, effort, effortKnown) = Agents.driver(for: target.agent).summarize(confirmations)
        if model == nil && effort == nil && !confirmations.isEmpty {
            for driver in Agents.all where driver.agent != target.agent {
                let alt = driver.summarize(confirmations)
                if alt.model != nil || alt.effort != nil || !alt.effortKnown {
                    (model, effort, effortKnown) = alt
                    break
                }
            }
        }
        let name = nonEmpty(model) ?? preset.model
        guard effortKnown else { return name }
        return "\(name) · \(nonEmpty(effort) ?? preset.effort)"
    }

    public var detail: String? { chatOutcome?.detail }

    /// Set when the preset asked for an effort and the agent said the new model has none (Claude Code: "Effort not supported for …"):
    /// the model changed, the effort did not. Our own sentence, not the screen line, so no other text on screen is ever shown.
    public var effortNote: String? {
        guard !preset.effort.isEmpty, confirmations.contains(where: { $0.hasPrefix("Effort not supported") }) else { return nil }
        return loc("%@ has no effort levels, so the effort (%@) was not set.", summary, preset.effort)
    }

    /// Whether the switch gets a notice on screen. A switch that worked shows one only when `successNotice` is on; one with a warning,
    /// or one that set the model but not the preset's effort, always does: the user has to know.
    public func showsNotice(successNotice: Bool) -> Bool { successNotice || warning != nil || effortNote != nil }

    public var logSummary: String {
        if case .orcaChat = target.host { return "Orca chat options verified" }
        if case .t3CodeChat = target.host { return "T3 Code chat options verified" }
        return summary
    }

    /// Whether the result was confirmed by the agent or read back from Orca's chat options.
    public var confirmed: Bool { !confirmations.isEmpty }

    private func nonEmpty(_ text: String?) -> String? {
        text.flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// Collects the time of each step (`slashcommand apply --trace`, app log). Meant to avoid asserting a cause before measuring.
public final class Trace: @unchecked Sendable {
    public private(set) var events: [(label: String, ms: Int)] = []
    public private(set) var notes: [String] = []
    private let start = DispatchTime.now()
    private var last = DispatchTime.now()

    public init() {}

    /// Records the time elapsed since the previous record under `label`.
    public func mark(_ label: String) {
        let now = DispatchTime.now()
        events.append((label, Int((now.uptimeNanoseconds - last.uptimeNanoseconds) / 1_000_000)))
        last = now
    }

    /// Appends a structured timing note (e.g. `gap 12ms`) without resetting the step timer.
    public func note(_ text: String) {
        notes.append(text)
    }

    public var totalMs: Int { Int((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000) }

    public var report: String {
        (events.map { "\($0.label) \($0.ms)ms" } + notes + ["total \(totalMs)ms"]).joined(separator: " · ")
    }
}

/// A wrapper that times each terminal call.
struct TracingIO: TerminalIO {
    let base: TerminalIO
    let trace: Trace

    func type(_ text: String) throws { try base.type(text); trace.mark("type") }
    func press(_ key: Key) throws { try base.press(key); trace.mark("key(\(key))") }
    func press(_ key: Key, count: Int) throws { try base.press(key, count: count); trace.mark("key(\(key)) x\(count)") }
    func screen() -> [String]? { let r = base.screen(); trace.mark("read"); return r }
    func draft() -> String? { let r = base.draft(); trace.mark("read draft"); return r }
    func snapshot() -> ScreenSnapshot? { let r = base.snapshot(); trace.mark("read"); return r }
    var screenLagMs: Int { base.screenLagMs }
    var nextFreshReadMs: Int { base.nextFreshReadMs }
    var lastFailure: String? { base.lastFailure }
    func freshSnapshot() -> ScreenSnapshot? { let r = base.freshSnapshot(); trace.mark("fresh read"); return r }
    func preflight() throws { try base.preflight() }
}

/// Counts writes submitted to the terminal so `Switcher` computes `SlashCommandError.Disposition` from the real trace rather than guessing at throw sites.
final class WriteCountingIO: TerminalIO {
    let base: TerminalIO
    private(set) var writes = 0

    init(base: TerminalIO) { self.base = base }

    func preflight() throws { try base.preflight() }

    func type(_ text: String) throws { writes += 1; try base.type(text) }
    func press(_ key: Key) throws { writes += 1; try base.press(key) }
    func press(_ key: Key, count: Int) throws {
        guard count > 0 else { return }
        writes += 1
        try base.press(key, count: count)
    }
    func screen() -> [String]? { base.screen() }
    func draft() -> String? { base.draft() }
    func snapshot() -> ScreenSnapshot? { base.snapshot() }
    var screenLagMs: Int { base.screenLagMs }
    var nextFreshReadMs: Int { base.nextFreshReadMs }
    var lastFailure: String? { base.lastFailure }
    func freshSnapshot() -> ScreenSnapshot? { base.freshSnapshot() }
}

public struct Switcher {
    public var trace: Trace?
    /// Called when claude is asking "Switch model?" and we decided not to answer (the argument is the model name).
    /// After that, it waits until the user chooses and then finishes the rest.
    public var onAwaitingUser: ((String) -> Void)?
    public var config: SlashCommandConfig
    public var claudeDefaults: ClaudeDefaults
    public var codexModels: () throws -> CodexModels
    public var grokModels: () -> GrokModels
    public var grokDefaults: GrokDefaults
    public var antigravityDefaults: AntigravityDefaults
    /// If nil (the default), finds the state folder «that session uses» each time it switches (`OpenCodeDefaults.resolve`).
    public var opencodeDefaults: OpenCodeDefaults?
    public var makeIO: (Target) throws -> TerminalIO
    public var sleep: (Int) -> Void
    /// Whether the agent found by its process (`AgentProof.process`) is still that process and still the terminal's foreground job.
    /// Checked after the first screen read and before each write during the switch.
    public var stillInFront: (Target) -> Bool
    /// Running version outside `AgentVersions.tested` for `target`, appended on `.agentUIChanged` failures.
    public var untestedVersion: (Target) -> String?
    /// Called when `GuardedIO` (audit mode) records a gate violation. Never receives screen text.
    public var onGateViolation: ((GateViolation) -> Void)?

    public init(config: SlashCommandConfig,
                claudeDefaults: ClaudeDefaults = ClaudeDefaults(),
                codexModels: @escaping () throws -> CodexModels = { try CodexModels.load() },
                grokModels: @escaping () -> GrokModels = { GrokModels.load() },
                grokDefaults: GrokDefaults = GrokDefaults(),
                antigravityDefaults: AntigravityDefaults = AntigravityDefaults(),
                opencodeDefaults: OpenCodeDefaults? = nil,
                makeIO: @escaping (Target) throws -> TerminalIO = Switcher.terminalIO,
                sleep: @escaping (Int) -> Void = { Thread.sleep(forTimeInterval: Double($0) / 1000) },
                stillInFront: @escaping (Target) -> Bool = Switcher.isStillInFront,
                untestedVersion: @escaping (Target) -> String? = AgentVersions.untestedRunningVersion(for:)) {
        self.config = config
        self.claudeDefaults = claudeDefaults
        self.codexModels = codexModels
        self.grokModels = grokModels
        self.grokDefaults = grokDefaults
        self.antigravityDefaults = antigravityDefaults
        self.opencodeDefaults = opencodeDefaults
        self.makeIO = makeIO
        self.sleep = sleep
        self.stillInFront = stillInFront
        self.untestedVersion = untestedVersion
    }

    /// The real check for `stillInFront`: the same pid with the same start time, still in the foreground group of its terminal (`pbi_pgid == e_tpgid`), and still that agent.
    /// A target without a process proof (a terminal on another computer, Ghostty 1.3, a target named on the command line) has nothing to check here.
    public static func isStillInFront(_ target: Target) -> Bool {
        guard case .process(let pid, let started) = target.proof else { return true }
        #if os(macOS)
        return ProcessTable.isForeground(pid: pid, started: started, agent: target.agent)
        #else
        return true
        #endif
    }

    /// The refusal when the agent found in a terminal is not its foreground job.
    static func notInFront(_ agent: Agent) -> String {
        loc("Not sent: %@ is not running in front in this terminal (it is stopped or in the background). Bring it back with fg, then press again.", agent.displayName)
    }

    /// The refusal when the agent left the foreground midway through a switch.
    static var leftTheFront: String {
        loc("Stopped: the agent is no longer running in front in this terminal, so nothing more was sent.")
    }

    func requireInFront(_ target: Target) throws {
        guard stillInFront(target) else { throw SlashCommandError(Switcher.notInFront(target.agent), reason: .noAgent) }
    }

    /// Computes `disposition` from the real write count, attaches `target`, and appends an unverified-version note on `.agentUIChanged`.
    private func finalize(_ error: Error, target: Target, writes: Int, backedOutWrites: Int? = nil) -> Error {
        guard var sc = error as? SlashCommandError else { return error }
        if sc.disposition != .awaitingUser && sc.disposition != .nothingToDo {
            if writes == 0 {
                sc.disposition = .nothingSent
            } else if sc.cleanlyAborted || (backedOutWrites != nil && writes == backedOutWrites) {
                sc.disposition = .backedOut
            } else {
                sc.disposition = .stoppedMidway
            }
        }
        if sc.target == nil { sc.target = target }
        if sc.reason == .agentUIChanged, let version = untestedVersion(target) {
            let note = loc("This %@ version (%@) is newer than the last one checked. Update Slash Command or report it.", target.agent.displayName, version)
            sc = sc.appending(note)
        }
        return sc
    }

    func openCodeDefaults(for target: Target) throws -> OpenCodeDefaults {
        if let opencodeDefaults { return opencodeDefaults }
        // If we are not protecting the defaults, we do not need to know which file it is.
        guard config.keepDefaults else { return OpenCodeDefaults() }
        var handle: String?
        if case .orca(let orca) = target.host { handle = orca }
        #if os(macOS)
        let processes = ProcessTable.snapshot().entries.map { (arguments: $0.arguments, environment: $0.environment) }
        return try OpenCodeDefaults.resolve(processes: processes, orcaHandle: handle)
        #else
        throw SlashCommandError(loc("Not switched: on Windows, Slash Command cannot tell which state folder OpenCode uses, so it cannot put back the default for new sessions. Set \"keepDefaults\": false in presets.json to switch OpenCode on Windows."), reason: .defaultsAtRisk)
        #endif
    }

    public static func terminalIO(for target: Target) throws -> TerminalIO {
        switch target.host {
        #if os(Windows)
        case .windowsConsole: return try WindowsConsoleIO(target: target)
        #endif
        case .ghostty(let terminalID):
            #if os(macOS)
            return GhosttyIO(terminalID: terminalID)
            #else
            throw SlashCommandError(loc("This is not supported on this operating system yet."), reason: .unsupportedApp)
            #endif
        case .orca(let handle):
            let io = OrcaIO(orca: Proc.locate("orca"), handle: handle)
            // For testing: exercises the path of terminals whose screen lags behind (Ghostty) in an Orca session.
            if let lag = ProcessInfo.processInfo.environment["SLASHCOMMAND_SCREEN_LAG_MS"].flatMap(Int.init), lag > 0 {
                return LaggingIO(base: io, lagMs: lag)
            }
            return io
        case .orcaChat, .t3CodeChat:
            throw SlashCommandError(unreadable(target.host), reason: .unsupportedApp)
        case .tmux(let socket, let pane):
            guard let tmux = Proc.locate("tmux") else { throw SlashCommandError(loc("The tmux command was not found."), reason: .ioFailed) }
            return TmuxIO(tmux: tmux, socket: socket, pane: pane)
        case .kitty(let socket, let window):
            guard let kitty = Proc.locate("kitty", extra: ["/Applications/kitty.app/Contents/MacOS"]) else {
                throw SlashCommandError(loc("The kitty command was not found."), reason: .ioFailed)
            }
            return KittyIO(kitty: kitty, socket: socket, window: window)
        case .wezterm(let socket, let pane):
            #if os(Windows)
            let directories = Detector.weztermExtraDirectories
            #else
            let directories = ["/Applications/WezTerm.app/Contents/MacOS"]
            #endif
            guard let wezterm = Proc.locate("wezterm", extra: directories) else {
                throw SlashCommandError(loc("The wezterm command was not found."), reason: .ioFailed)
            }
            #if os(Windows)
            let pinned = try socket ?? Detector.windowsWezTermSocket(frontPID: target.windowsFrontPID)
            return WindowsWezTermIO(base: WezTermIO(wezterm: wezterm, socket: pinned, pane: pane), frontPID: target.windowsFrontPID)
            #else
            return WezTermIO(wezterm: wezterm, socket: socket, pane: pane)
            #endif
        case .iterm(let sessionID):
            #if os(macOS)
            return ITermIO(sessionID: sessionID)
            #else
            throw SlashCommandError(loc("This is not supported on this operating system yet."), reason: .unsupportedApp)
            #endif
        }
    }

    static func unreadable(_ host: TerminalHost) -> String {
        switch host {
        #if os(Windows)
        case .windowsConsole: return String(describing: WindowsTerminal.unreadable)
        #endif
        case .ghostty:
            return loc("Not switched: could not read the Ghostty screen. Allow Slash Command in System Settings → Privacy & Security → %@.", SettingsNames.accessibility)
        case .orca:
            return loc("Not switched: could not read the Orca terminal screen.")
        case .orcaChat:
            return loc("Terminal screen and keyboard operations are not supported in Orca chats.")
        case .t3CodeChat:
            return loc("Terminal screen and keyboard operations are not supported in T3 Code chats.")
        case .tmux, .kitty, .wezterm, .iterm:
            return loc("Not switched: could not read the %@ screen. Check that the target is still there.", host.appName)
        }
    }

    public struct Planned {
        public let slot: Slot
        public let preset: AgentPreset
        public let steps: [Step]
        /// The steps to use instead when `steps` closed the picker and backed out cleanly. They touch the new-session default, so it must be put back after running.
        public let fallback: [Step]?
    }

    /// The agent's settings for preset number `slot` (1-based).
    public func preset(slot: Int, agent: Agent) throws -> AgentPreset {
        try preset(slot: slot, agent: agent, requiresModel: true)
    }

    private func preset(slot: Int, agent: Agent, requiresModel: Bool) throws -> AgentPreset {
        guard slot >= 1, slot <= config.slots.count else {
            throw SlashCommandError(loc("There is no preset %@ (there are %@).", slot, config.slots.count), reason: .presetInvalid)
        }
        guard let preset = config.slots[slot - 1].preset(for: agent) else {
            throw SlashCommandError(loc("Preset %@ has no %@ entry.", slot, agent.displayName), reason: .presetInvalid)
        }
        // Shared by switching and launching: reject terminal control bytes before either path can send them.
        guard ![preset.model, preset.effort].contains(where: { value in
            value.unicodeScalars.contains { $0.value <= 0x1F || $0.value == 0x7F || (0x80...0x9F).contains($0.value) || $0 == "\\" }
        }) else {
            throw SlashCommandError(loc("Not switched: preset %@ for %@ contains a control character or a backslash. Fix it in Settings or the presets file.", slot, agent.displayName), reason: .presetInvalid)
        }
        // A chat may take an effort alone, but a preset with neither value would change nothing and still be reported as done.
        if preset.model.trimmingCharacters(in: .whitespaces).isEmpty,
           requiresModel || preset.effort.trimmingCharacters(in: .whitespaces).isEmpty {
            throw SlashCommandError(loc("Preset %@: enter a model for %@.", slot, agent.displayName), reason: .presetInvalid)
        }
        return preset
    }

    /// `slot` is 1-based.
    public func plan(slot: Int, agent: Agent) throws -> Planned {
        let preset = try preset(slot: slot, agent: agent)
        let chosen = config.slots[slot - 1]
        switch agent {
        case .claude:
            // Confirming with "this session only" in the picker does not touch the defaults. Use commands only when the picker has no row for that model.
            let picker = Plans.claudePicker(modelLabel: ClaudeModels.rowLabel(preset.model), effort: preset.effort,
                                            saveAsDefault: !config.keepDefaults, acceptSwitch: config.acceptSwitchPrompt)
            return Planned(slot: chosen, preset: preset, steps: picker,
                           fallback: Plans.claude(preset, acceptSwitch: config.acceptSwitchPrompt))
        case .codex:
            let selection = try codexModels().selection(of: preset)
            let steps = Plans.codex(modelIndex: selection.modelIndex, displayName: selection.displayName,
                                    effortLabel: selection.effortLabel)
            return Planned(slot: chosen, preset: preset, steps: steps, fallback: nil)
        case .grok, .antigravity, .opencode:
            // These agents are driven by their own drivers (`GrokDriver`, `AntigravityDriver`, `OpenCodeDriver`) that watch the screen, not by a step list.
            return Planned(slot: chosen, preset: preset, steps: [], fallback: nil)
        }
    }

    /// Send only when the input box is visible: if something like a permission prompt is up, the Enter we send would approve it.
    /// The screen and the draft are read at once.
    func readyScreen(_ io: TerminalIO, target: Target) throws -> ScreenSnapshot {
        // Judging from a stale screen would miss a window that just appeared; always look at the screen as it is now.
        guard let screen = io.freshSnapshot() else {
            if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
            throw SlashCommandError(Switcher.unreadable(target.host), reason: .screenUnreadable)
        }
        guard Readiness.inputVisible(agent: target.agent, screen: screen.lines) else {
            throw SlashCommandError(loc("Not switched: the %@ input box is not visible. If a permission prompt or a picker is showing, deal with that first.", target.agent.displayName), reason: .agentNotReady)
        }
        // An input box on screen does not show whose it is: after Ctrl+Z the agent's last screen can stay above the shell prompt.
        try requireInFront(target)
        return screen
    }

    /// If `deferFinalCheck` is true, puts the default back only once and returns; the caller shows the notification and then calls `verifyRestore`.
    /// A switch that writes the agent's defaults file, with keepDefaults on, needs that file to be the one this app restores.
    func requireRestorableDefaults(_ target: Target) throws {
        guard config.keepDefaults, !target.defaultsAreLocal else { return }
        if case .orca = target.host {
            throw SlashCommandError(loc("Not switched: this agent saves the choice as its default for new sessions, and this Orca terminal runs on another computer, so that default could not be put back. Turn keepDefaults off to switch it there."), reason: .defaultsAtRisk)
        }
        if case .ghostty = target.host {
            throw SlashCommandError(loc("Not switched: this agent saves the choice as its default for new sessions, and this Ghostty version does not show whether the agent runs on this computer, so that default could not be put back. Update Ghostty to 1.4 or later, or turn keepDefaults off."), reason: .defaultsAtRisk)
        }
        throw SlashCommandError(loc("Not switched: this agent saves the choice as its default for new sessions, and WezTerm does not show whether this pane runs on this computer, so that default could not be put back. Use Windows Terminal or Orca, or turn keepDefaults off."), reason: .defaultsAtRisk)
    }

    public func apply(slot: Int, to target: Target, deferFinalCheck: Bool = false) throws -> SwitchResult {
        trace?.mark("ready")
        if case .orcaChat(let sessionID) = target.host {
            do {
                let preset = try preset(slot: slot, agent: target.agent, requiresModel: false)
                let outcome = try OrcaChatDriver(sessionID: sessionID).apply(preset)
                return SwitchResult(target: target, slotName: config.slots[slot - 1].name, preset: preset,
                                    warning: nil, confirmations: outcome.confirmations, pendingRestore: nil, chatOutcome: outcome)
            } catch let error as SlashCommandError {
                throw error.target == nil ? error.with(target: target) : error
            }
        }
        if case .t3CodeChat(let pid, let route) = target.host {
            #if os(macOS)
            do {
                guard slot >= 1, slot <= config.slots.count else {
                    throw SlashCommandError(loc("There is no preset %@ (there are %@).", slot, config.slots.count), reason: .presetInvalid)
                }
                let switched = try T3CodeView.makeDriver(pid: pid, expectedRoute: route).apply { authoritativeAgent in
                    try self.preset(slot: slot, agent: authoritativeAgent, requiresModel: false)
                }
                let finalTarget = Target(host: target.host, agent: switched.agent, label: target.label)
                return SwitchResult(target: finalTarget, slotName: config.slots[slot - 1].name, preset: switched.preset,
                                    warning: nil, confirmations: switched.outcome.confirmations, pendingRestore: nil, chatOutcome: switched.outcome)
            } catch let error as SlashCommandError {
                throw error.target == nil ? error.with(target: target) : error
            }
            #else
            throw SlashCommandError(loc("This is not supported on this operating system yet."), reason: .unsupportedApp)
            #endif
        }
        let chosenSlot: Slot
        let chosenPreset: AgentPreset
        let raw: TerminalIO
        do {
            let planned = try plan(slot: slot, agent: target.agent)
            chosenSlot = planned.slot
            chosenPreset = planned.preset
            trace?.mark("plan")
            raw = try makeIO(target)
            try raw.preflight()
        } catch {
            throw finalize(error, target: target, writes: 0)
        }
        let tracedIO: TerminalIO = trace.map { TracingIO(base: raw, trace: $0) } ?? raw
        let counter = WriteCountingIO(base: tracedIO)
        let guarded = GuardedIO(base: counter, grammar: AgentGrammars.grammar(for: target.agent),
                                mode: .audit, trace: trace, onViolation: onGateViolation)
        let io: TerminalIO = guarded
        var backedOutWrites: Int?

        do {
            let traced = trace
            let timedSleep: (Int) -> Void = { ms in self.sleep(ms); traced?.mark("wait(\(ms))") }
            let env = DriverEnv(switcher: self, target: target, slot: chosenSlot, sleep: timedSleep,
                                deferFinalCheck: deferFinalCheck, onPickerBackout: { backedOutWrites = counter.writes })
            let outcome = try Agents.driver(for: target.agent).apply(chosenPreset, io: io, env: env)
            return SwitchResult(target: target, slotName: chosenSlot.name, preset: chosenPreset,
                                warning: outcome.warning, confirmations: outcome.confirmations,
                                pendingRestore: outcome.pendingRestore)
        } catch {
            throw finalize(error, target: target, writes: counter.writes, backedOutWrites: backedOutWrites)
        }
    }

    /// Leaves the model alone and moves only effort up or down by one step.
    public func stepEffort(up: Bool, on target: Target) throws -> SwitchResult {
        trace?.mark("ready")
        if case .orcaChat(let sessionID) = target.host {
            do {
                let outcome = try OrcaChatDriver(sessionID: sessionID).stepEffort(up: up)
                let preset = AgentPreset(model: target.agent.rawValue, effort: up ? loc("one level up") : loc("one level down"))
                return SwitchResult(target: target, slotName: "", preset: preset,
                                    warning: nil, confirmations: outcome.confirmations, pendingRestore: nil, chatOutcome: outcome)
            } catch let error as SlashCommandError {
                throw error.target == nil ? error.with(target: target) : error
            }
        }
        if case .t3CodeChat(let pid, let route) = target.host {
            #if os(macOS)
            do {
                let stepped = try T3CodeView.makeDriver(pid: pid, expectedRoute: route).stepEffort(up: up)
                let finalTarget = Target(host: target.host, agent: stepped.agent, label: target.label)
                let preset = AgentPreset(model: stepped.agent.rawValue, effort: up ? loc("one level up") : loc("one level down"))
                return SwitchResult(target: finalTarget, slotName: "", preset: preset,
                                    warning: nil, confirmations: stepped.outcome.confirmations, pendingRestore: nil, chatOutcome: stepped.outcome)
            } catch let error as SlashCommandError {
                throw error.target == nil ? error.with(target: target) : error
            }
            #else
            throw SlashCommandError(loc("This is not supported on this operating system yet."), reason: .unsupportedApp)
            #endif
        }
        let raw: TerminalIO
        do {
            raw = try makeIO(target)
            try raw.preflight()
        } catch {
            throw finalize(error, target: target, writes: 0)
        }
        let tracedIO: TerminalIO = trace.map { TracingIO(base: raw, trace: $0) } ?? raw
        let counter = WriteCountingIO(base: tracedIO)
        let guarded = GuardedIO(base: counter, grammar: AgentGrammars.grammar(for: target.agent),
                                mode: .audit, trace: trace, onViolation: onGateViolation)
        let io: TerminalIO = guarded
        let traced = trace
        let timedSleep: (Int) -> Void = { ms in self.sleep(ms); traced?.mark("wait(\(ms))") }
        do {
            let env = DriverEnv(switcher: self, target: target, slot: nil, sleep: timedSleep,
                                deferFinalCheck: false, onPickerBackout: {})
            let outcome = try Agents.driver(for: target.agent).stepEffort(up: up, io: io, env: env)
            let preset = AgentPreset(model: target.agent.rawValue, effort: up ? loc("one level up") : loc("one level down"))
            return SwitchResult(target: target, slotName: "", preset: preset,
                                warning: outcome.warning, confirmations: outcome.confirmations,
                                pendingRestore: outcome.pendingRestore)
        } catch {
            throw finalize(error, target: target, writes: counter.writes)
        }
    }

    /// Switches with claude's `/model X` and `/effort Y` commands. Both also change the new-session default, so it is put back to its pre-switch value.
    func applyClaudeCommands(_ steps: [Step], io: TerminalIO, target: Target, screen: ScreenSnapshot,
                             sleep timedSleep: @escaping (Int) -> Void, deferFinalCheck: Bool) throws -> DriverOutcome {
        let before = config.keepDefaults ? claudeDefaults.snapshot() : nil
        // If the defaults file cannot be read, the value to put back is unknown; stop before sending anything.
        if let before { try DefaultsFile.refuseIfUnreadable(before, name: "claude") }
        var runner = Runner(io: io, sleep: timedSleep, stamp: { claudeDefaults.stamp() }, initial: screen)
        runner.onAwaitingUser = onAwaitingUser
        runner.stillInFront = { self.stillInFront(target) }
        let confirmations: [String]
        do {
            confirmations = try runner.run(steps)
        } catch let error as SlashCommandError where error.awaitingUser {
            // No reply came while waiting. If Yes is chosen later, claude writes the default then, and we have already let go; report it as it is.
            // Keep what the first error quoted from the screen (the model claude asks about), so the log still leaves it out.
            let advice = loc("If you confirm now, this model also becomes the default for new sessions and the effort has to be set separately (cancel and press again to get both).")
            var wrapped = SlashCommandError(error.message + " " + advice, reason: error.reason, disposition: .awaitingUser).quoting(error.quoted).quotingOutput(error.quotedOutput)
            wrapped.logMessage = error.logMessage.map { $0 + " " + advice }
            wrapped.awaitingUser = true
            throw wrapped
        } catch {
            // Even if it stopped midway, an earlier command may already have changed the default; put it back and then report the failure.
            if let before {
                timedSleep(300)
                _ = claudeDefaults.restore(to: before)
                trace?.mark("restore defaults")
            }
            throw error
        }

        var warning: String?
        var pending: DefaultsSnapshot?
        if let before {
            // The result line of the last command was confirmed, so the file has already been written. Put it back right away and look once more to guard against a late write.
            if case .failed(let reason) = claudeDefaults.restore(to: before) {
                warning = loc("Could not put back the default for new sessions: %@", reason)
            }
            trace?.mark("restore defaults")
            if deferFinalCheck {
                pending = before
            } else if let late = verifyRestore(before) {
                warning = late
            }
        }
        return DriverOutcome(confirmations: confirmations, warning: warning, pendingRestore: pending)
    }

    /// Waits a moment, checks again that the default is as it was, and puts it back if not. Returns the reason if it cannot be put back.
    public func verifyRestore(_ before: DefaultsSnapshot) -> String? {
        sleep(250)
        trace?.mark("wait(250)")
        if case .failed(let reason) = claudeDefaults.restore(to: before) {
            return loc("Could not put back the default for new sessions: %@", reason)
        }
        return nil
    }
}

/// Runs a list of steps on the terminal.
public struct Runner {
    public let io: TerminalIO
    public let sleep: (Int) -> Void
    /// An external signal (the modification time of claude's defaults file). If nil, only the screen is used.
    public let stamp: (() -> Int64?)?
    /// The screen before running. The text being typed and any result lines already showing are known from here.
    public let initial: ScreenSnapshot?

    /// Called when we do not answer claude's "Switch model?" dialog. Waits for `awaitUserMs` for the user to choose.
    public var onAwaitingUser: ((String) -> Void)?
    static let awaitUserMs = 20_000
    /// Whether the agent is still the terminal's foreground job. Checked before every write during the switch,
    /// since the agent can be quit or suspended at any point.
    public var stillInFront: () -> Bool = { true }

    /// Time elapsed since the screen was last read. Used to know whether "reading now gives a fresh screen" in terminals whose screen lags behind.
    private final class ReadClock {
        var last = DispatchTime.now()
        var slept = 0
        func elapsedMs() -> Int {
            max(Int((DispatchTime.now().uptimeNanoseconds - last.uptimeNanoseconds) / 1_000_000), slept)
        }
        func reset() { last = .now(); slept = 0 }
    }
    private let clock = ReadClock()

    public init(io: TerminalIO, sleep: @escaping (Int) -> Void,
                stamp: (() -> Int64?)? = nil, initial: ScreenSnapshot? = nil) {
        self.io = io
        self.sleep = sleep
        self.stamp = stamp
        self.initial = initial
    }

    /// The terminal tracks the age of its cached screen, including reads outside this runner.
    private func freshSnapshot() -> ScreenSnapshot? {
        defer { clock.reset() }
        return io.freshSnapshot()
    }

    /// The returned values are the result lines that `expectResult` saw.
    @discardableResult
    public func run(_ steps: [Step]) throws -> [String] {
        var armedStamp: Int64?
        var armedLines: [String] = []
        var confirmations: [String] = []
        // Results that were passed without looking at the screen (by the defaults file signal alone); after the end, look for their phrase on the screen.
        var unseen: [(prefix: String, command: String?)] = []
        // The command line typed last ("/model sonnet"). Used at the end to find that command and its reply on the screen.
        var typedCommand: String?
        // The step `stepEffort` moved to. Used to accept a confirmation dialog only when it asks about «that step».
        var stepped: String?
        // True right after `waitForStamp` confirmed the result on a fresh screen with no keys sent since,
        // so an immediately following `expectInput(fresh: true)` does not wait another full cache cycle.
        var screenIsFresh = false
        func wanted(_ values: [String]) -> [String] {
            values.compactMap { $0 == Step.steppedEffort ? stepped : $0 }
        }
        steps: for step in steps {
            let previousStepReadFresh = screenIsFresh
            screenIsFresh = false
            if let reason = io.lastFailure { throw SlashCommandError(reason, reason: .targetMoved) }
            switch step {
            case .text(let text):
                try requireInFront()
                let isCommit = text == "\r" || text == "s" || (!text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber })
                if isCommit {
                    try io.sendCommit(text, expect: { $0.isPicker })
                } else {
                    try io.sendText(text)
                }
                let line = text.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }.map(String.init).joined()
                if line.hasPrefix("/") { typedCommand = line }
            case .key(let key):
                try requireInFront()
                switch key {
                case .enter:
                    try io.sendCommit(.enter, expect: { $0.isInput || $0.isPicker })
                case .escape:
                    try io.sendCancel(.escape, expect: { $0.isPicker })
                case .up, .down, .left, .right:
                    try io.sendNavigate(key)
                default:
                    try io.press(key)
                }
            case .wait(let ms):
                sleep(ms)
            case .expectDraft(let text, let timeoutMs, let failure):
                try expectDraft(text, timeoutMs: timeoutMs, failure: failure)
            case .expect(let needle, let alternates, let bottom, let timeoutMs, let abort, let failure, let reason):
                if try !waitFor([needle] + alternates, bottom: bottom, timeoutMs: timeoutMs) {
                    _ = try? run(abort)
                    throw SlashCommandError(failure, reason: reason)
                }
            case .expectPicker(let header, let footer, let timeoutMs, let abort, let failure):
                let shown = try poll(timeoutMs: timeoutMs) { lines in
                    guard let open = Picker.open(lines) else { return false }
                    return (header.map { Picker.header(open.header, matches: $0) } ?? true) && (footer.map { open.footer.contains($0) } ?? true)
                }
                if !shown {
                    // If the window is low, the picker's bottom hint line is cut off and we cannot recognize it although it is open. If the header and the cursor row are visible, it is that picker:
                    // close it instead of ending with it left open (before, it said "did not open" and left the picker; measured 2026-10-12).
                    if let header, let lines = io.screen(), Picker.clipped(lines, header: header) {
                        try requireInFront()
                        try io.sendCancel(.escape, expect: { $0.isPicker })
                        _ = try poll(timeoutMs: 1500) { !Picker.clipped($0, header: header) }
                        var error = SlashCommandError(loc("Nothing was changed: the window is too low to show the whole model picker. Make it taller, then press again."), reason: .agentUIChanged)
                        if let after = io.screen(), !Picker.clipped(after, header: header), !Picker.isOpen(after),
                           Readiness.claudePromptVisible(after) || Readiness.codexComposerVisible(after) {
                            error.cleanlyAborted = true
                        }
                        throw error
                    }
                    _ = try? run(abort)
                    throw SlashCommandError(failure, reason: .agentUIChanged)
                }
            case .arm:
                armedStamp = stamp?() ?? nil
                // The baseline is read now; an older screen could hide a result line that is already there.
                guard let lines = io.screen() else {
                    if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
                    throw SlashCommandError(loc("Stopped: could not read the terminal screen."), reason: .screenUnreadable)
                }
                armedLines = lines
            case .expectResult(let prefix, let command, let acceptSwitchTo, let timeoutMs, let failure):
                if io.screenLagMs > 0, stamp != nil {
                    if let seen = try waitForStamp(prefix: prefix, command: command, acceptSwitchTo: wanted(acceptSwitchTo),
                                                   armedStamp: armedStamp, armedLines: armedLines,
                                                   timeoutMs: timeoutMs, failure: failure) {
                        confirmations.append(seen)
                        screenIsFresh = true
                    } else {
                        unseen.append((prefix, typedCommand))
                        screenIsFresh = false
                    }
                } else {
                    let found = try waitForResult(prefix: prefix, command: command, acceptSwitchTo: wanted(acceptSwitchTo),
                                                  armedStamp: armedStamp, armedLines: armedLines,
                                                  timeoutMs: timeoutMs, failure: failure)
                    confirmations.append(found.result)
                    screenIsFresh = false
                }
            case .selectRow(let label, let via, let timeoutMs, let abort, let failure):
                if try !selectRow(label: label, via: via, timeoutMs: timeoutMs) {
                    throw try aborted(abort, failure)
                }
            case .setEffort(let level, let timeoutMs, let abort, let failure):
                switch try setEffort(level, timeoutMs: timeoutMs) {
                case .set: break
                case .unsupported(let note): confirmations.append(note)
                case .failed: throw try aborted(abort, failure)
                }
            case .expectCurrentRow(let abort, let failure):
                guard let lines = io.screen() else {
                    if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
                    throw SlashCommandError(loc("Stopped: could not read the terminal screen."), reason: .screenUnreadable)
                }
                let rows = Picker.rows(lines)
                guard let cursor = rows.first(where: \.selected), cursor.current else {
                    throw try aborted(abort, failure)
                }
            case .stepEffort(let up, let timeoutMs, let abort):
                switch try stepEffort(up: up, timeoutMs: timeoutMs) {
                case .moved(let level):
                    stepped = level
                    // Record the value seen here, in case the result line after the picker closes does not show the effort.
                    confirmations.append("Set effort level to \(level)")
                case .stopped(let reason, let atEdge, let log):
                    var error = try aborted(abort, reason, reason: atEdge ? .agentRefused : .agentUIChanged)
                    if error.message == reason, let log { error.logMessage = log }
                    error.nothingToDo = atEdge
                    throw error
                }
            case .stepRow(let up, let timeoutMs, let abort):
                if case .stopped(let reason, let atEdge, let log) = try stepRow(up: up, timeoutMs: timeoutMs) {
                    var error = try aborted(abort, reason, reason: atEdge ? .agentRefused : .agentUIChanged)
                    if error.message == reason, let log { error.logMessage = log }
                    error.nothingToDo = atEdge
                    throw error
                }
            case .expectInput(let agent, let acceptSwitchTo, let fresh, let timeoutMs, let abort, let failure):
                let needFresh = fresh && !previousStepReadFresh
                switch try waitForInput(agent: agent, acceptSwitchTo: wanted(acceptSwitchTo), fresh: needFresh, timeoutMs: timeoutMs) {
                case .ready:
                    break
                case .declined:
                    // "No, go back" returns to the picker: close the picker and report that nothing was changed.
                    _ = try? run(abort)
                    throw Runner.declined()
                case .timedOut:
                    if let asking = io.screen().flatMap(ClaudeScreen.switchPrompt) { throw Runner.awaitingSwitch(asking) }
                    if let reason = io.lastFailure { throw SlashCommandError(reason, reason: .targetMoved) }
                    _ = try? run(abort)
                    if let reason = io.lastFailure { throw SlashCommandError(reason, reason: .targetMoved) }
                    throw SlashCommandError(failure, reason: .agentUIChanged)
                }
            case .closePicker:
                try closePicker()
            case .capture(let prefixes, let afterCommand):
                // The switch is done; a result that cannot be read is no failure. But the keys after it (Codex's Ctrl+Y) would go to a
                // screen nobody saw, so nothing more is sent.
                guard let lines = io.screen() else { break steps }
                if let afterCommand {
                    if let found = ClaudeScreen.latestResult(lines, command: afterCommand, prefixes: prefixes),
                       prefixes.contains(where: { found.hasPrefix($0) }) {
                        confirmations.append(found)
                    }
                } else if let found = prefixes.compactMap({ Runner.matching(lines, prefix: $0).last }).last {
                    confirmations.append(found)
                }
            }
        }
        if !unseen.isEmpty {
            // Other claude sessions also write the defaults file, so the file changing alone does not prove «our command» ran.
            // Read a fresh screen once at the end and count it as success only if the result line made this time is «visible».
            guard let snap = freshSnapshot() else {
                if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
                throw SlashCommandError(loc("Could not read the terminal screen, so the result could not be checked."), reason: .screenUnreadable)
            }
            let before = initial?.lines ?? []
            for (prefix, command) in unseen {
                let now = ClaudeScreen.results(snap.lines, prefix: prefix)
                if Runner.isNew(now, since: ClaudeScreen.results(before, prefix: prefix)), let found = now.last {
                    confirmations.append(found)
                } else if let command, let reply = ClaudeScreen.reply(toCommand: command, in: snap.lines), reply.hasPrefix(prefix) {
                    // Even if the same switch is repeated and the number of lines is unchanged, that reply is below the command we typed.
                    confirmations.append(reply)
                } else {
                    throw SlashCommandError(loc("The command was sent, but Claude Code's result line (%@ …) is not on screen. Check on screen whether it changed.", prefix), reason: .agentUIChanged)
                }
            }
        }
        return confirmations
    }

    /// For terminals whose screen lags behind (Ghostty): uses claude rewriting the defaults file when a command runs as the signal.
    /// The screen is read only when it is not stale, to see whether a confirmation dialog appeared and whether claude refused.
    ///
    /// Return value: nil if we passed on the file signal (the result phrase has not been seen yet), or the line if a new result line was seen on the screen.
    /// Some commands do not rewrite the file: `/effort max` applies only to this session and leaves the defaults file as it is (measured on 2.1.283).
    private func waitForStamp(prefix: String, command: String?, acceptSwitchTo: [String], armedStamp: Int64?, armedLines: [String],
                              timeoutMs: Int, failure: String) throws -> String? {
        let started = DispatchTime.now()
        var simulated = 0
        var accepted = false
        let repliedBefore = ClaudeScreen.commandReply(armedLines, command: command)
        let matchedBefore = ClaudeScreen.results(armedLines, prefix: prefix)
        // If a confirmation dialog is up and waiting for the user's choice, the model name. Also watches when the dialog went away.
        var awaiting: String?
        var goneAt: Int?
        var deadline = timeoutMs
        while true {
            if (stamp?() ?? nil) != armedStamp {
                // Right after writing the file, claude puts the text being typed back in the input box. Wait briefly so the next Ctrl+S does not overlap with it.
                sleep(120)
                clock.slept += 120
                return nil
            }
            let elapsed = max(Int((DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000), simulated)
            if clock.elapsedMs() >= io.screenLagMs {
                guard let snap = io.snapshot() else {
                    if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
                    throw SlashCommandError(loc("Stopped: could not read the terminal screen."), reason: .screenUnreadable)
                }
                clock.reset()
                // The file did not change, but this command's result newly appeared on screen.
                let matched = ClaudeScreen.results(snap.lines, prefix: prefix)
                if Runner.isNew(matched, since: matchedBefore), Readiness.claudePromptVisible(snap.lines), let seen = matched.last {
                    return seen
                }
                if command != nil, let reply = ClaudeScreen.commandReply(snap.lines, command: command),
                   reply != repliedBefore, !reply.hasPrefix(prefix), Readiness.claudePromptVisible(snap.lines) {
                    throw Runner.refused(reply)
                }
                if !accepted, try acceptSwitch(snap.lines, to: acceptSwitchTo) { accepted = true }
                if !accepted, let asking = ClaudeScreen.switchPrompt(snap.lines) {
                    if awaiting == nil { onAwaitingUser?(asking); deadline = Runner.awaitUserMs }
                    awaiting = asking
                    goneAt = nil
                } else if awaiting != nil {
                    // The dialog went away. If it was Yes, the file will change soon. If it does not change after a short wait, it was No.
                    if let gone = goneAt, elapsed - gone >= 700 { throw Runner.declined() }
                    goneAt = goneAt ?? elapsed
                }
            }
            if elapsed >= deadline { throw awaiting.map(Runner.awaitingSwitch) ?? SlashCommandError(failure, reason: .agentUIChanged) }
            sleep(15)
            simulated += 15
            clock.slept += 15
        }
    }

    /// Waits until the input box at the bottom shows exactly `text`, the command just typed. The Enter that follows then goes to that box:
    /// an input box that is drawn but does not take the keys (an editing mode, a dialog that came up) never gets it,
    /// and neither does a box that holds more lines below the command (a draft that was not stashed).
    private func expectDraft(_ text: String, timeoutMs: Int, failure: String) throws {
        func shown(_ snap: ScreenSnapshot) -> String? { snap.draft ?? ClaudeScreen.promptText(snap.lines) }
        let started = DispatchTime.now()
        var simulated = 0
        var last: ScreenSnapshot
        while true {
            // A terminal whose screen lags behind (Ghostty) could show the box from before the keys arrived.
            guard let snap = io.screenLagMs > 0 ? freshSnapshot() : io.snapshot() else {
                if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
                throw SlashCommandError(loc("Stopped: could not read the terminal screen."), reason: .screenUnreadable)
            }
            if shown(snap) == text, ClaudeScreen.typedCommandVisible(snap.lines), ClaudeScreen.promptIsSingleLine(snap.lines) { return }
            last = snap
            let real = Int((DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000)
            if max(real, simulated) >= timeoutMs { break }
            sleep(Runner.pollMs)
            simulated += Runner.pollMs
        }
        // Ctrl+S did not stash the draft, so the command was typed after it: take back only the command's characters, nothing else.
        if let before = initial.flatMap(shown), !before.isEmpty, shown(last) == before + text, Readiness.claudePromptVisible(last.lines) {
            try requireInFront()
            try io.press(.backspace, count: text.count)
        }
        throw SlashCommandError(failure, reason: .agentUIChanged)
    }

    /// Before sending a key, confirm the agent process is still the terminal's foreground job.
    private func requireInFront() throws {
        guard stillInFront() else {
            throw SlashCommandError(Switcher.leftTheFront, reason: .targetMoved)
        }
    }

    /// A reply directly below the command that is not what we were waiting for.
    static func refused(_ reply: String) -> SlashCommandError {
        // Cancelling in the confirmation dialog makes claude leave "Kept model as …": that is the user's choice, not a refusal.
        if reply.hasPrefix("Kept model as") { return declined() }
        let shown = String(reply.prefix(120))
        return SlashCommandError(loc("Claude Code did not accept it: %@", shown), reason: .agentRefused).quoting([shown])
    }

    /// The user chose "No, go back" in the confirmation dialog.
    static func declined() -> SlashCommandError {
        var error = SlashCommandError(loc("Nothing was changed: the confirmation was cancelled."), reason: .agentRefused, disposition: .nothingToDo)
        error.nothingToDo = true
        return error
    }

    /// claude is asking whether to change the model; we do not answer and hand it to the user.
    static func awaitingSwitch(_ model: String) -> SlashCommandError {
        var error = SlashCommandError(loc("Claude Code is asking whether to switch to %@ (it re-reads the conversation). Press Enter to switch.", model), reason: .agentNotReady, disposition: .awaitingUser).quoting([model])
        error.awaitingUser = true
        return error
    }

    /// If claude's confirmation dialog is asking to switch to «the value we chose» (the model name or effort step), accept it with Enter.
    /// If it is not that dialog or the value differs, send nothing.
    private func acceptSwitch(_ lines: [String], to wanted: [String]) throws -> Bool {
        guard !wanted.isEmpty, let asked = ClaudeScreen.switchPrompt(lines) else { return false }
        let row = Picker.Row(number: 1, label: asked, selected: true, current: false)
        guard wanted.contains(where: { Picker.index(of: $0, in: [row]) != nil }) else { return false }
        // In a terminal whose screen can be out of date (Ghostty), the dialog may already be gone: press Enter only if a fresh screen still shows the same dialog.
        // The terminal's own fresh read is used: it knows when it last read, whereas this Runner's clock is not reset by every read.
        if io.screenLagMs > 0 {
            defer { clock.reset() }
            guard let fresh = io.freshSnapshot(), ClaudeScreen.switchPrompt(fresh.lines) == asked else { return false }
        }
        try requireInFront()
        try io.sendCommit(.enter, expect: { $0.isConfirm })
        return true
    }

    private func waitForResult(prefix: String, command: String?, acceptSwitchTo: [String], armedStamp: Int64?, armedLines: [String],
                               timeoutMs: Int, failure: String) throws -> (result: String, lines: [String]) {
        let started = DispatchTime.now()
        var simulated = 0
        var accepted = false
        // If the same phrase was on screen from before the command, count it as this command's result only when that line is «new» or the defaults file «changed».
        let matchedBefore = ClaudeScreen.results(armedLines, prefix: prefix)
        let repliedBefore = ClaudeScreen.commandReply(armedLines, command: command)
        // A terminal that gives the draft separately (Orca) uses that value; otherwise look at the input box line on the screen.
        func draft(_ snap: ScreenSnapshot) -> String {
            snap.draft ?? ClaudeScreen.promptText(snap.lines) ?? ""
        }
        let draftBefore = initial.map(draft) ?? ""
        var awaiting: String?
        var goneAt: Int?
        var deadline = timeoutMs
        while true {
            guard let snap = io.snapshot() else {
                if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
                throw SlashCommandError(loc("Stopped: could not read the terminal screen."), reason: .screenUnreadable)
            }
            let elapsed = max(Int((DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000), simulated)

            let stampChanged = stamp != nil && (stamp?() ?? nil) != armedStamp
            let matched = ClaudeScreen.results(snap.lines, prefix: prefix)
            let fresh = matchedBefore.isEmpty || stampChanged || Runner.isNew(matched, since: matchedBefore)
            // The input box is «visible» again, so the next command's Enter does not press a confirmation dialog that came up in between.
            let promptBack = Readiness.claudePromptVisible(snap.lines)
            // If there was text being typed, it «came back» in the input box. The user may have typed more meanwhile, so whether it is the same is not checked.
            let draftBack = draftBefore.isEmpty || !draft(snap).isEmpty
            if let result = matched.last, fresh, promptBack, draftBack {
                return (result, snap.lines)
            }
            // If a different reply appears directly below the command (e.g. Model 'x' not found), finish with that instead of waiting.
            if promptBack, command != nil, let reply = ClaudeScreen.commandReply(snap.lines, command: command),
               reply != repliedBefore, !reply.hasPrefix(prefix) {
                throw Runner.refused(reply)
            }
            if !accepted, try acceptSwitch(snap.lines, to: acceptSwitchTo) { accepted = true }
            if !accepted, let asking = ClaudeScreen.switchPrompt(snap.lines) {
                if awaiting == nil { onAwaitingUser?(asking); deadline = Runner.awaitUserMs }
                awaiting = asking
                goneAt = nil
            } else if awaiting != nil {
                // The dialog went away yet no result came: it was "No, go back".
                if let gone = goneAt, elapsed - gone >= 700 { throw Runner.declined() }
                goneAt = goneAt ?? elapsed
            }
            if elapsed >= deadline, let awaiting { throw Runner.awaitingSwitch(awaiting) }
            if elapsed >= deadline {
                // Only quote a new reply directly below our command, never unrelated conversation output.
                let reply = command != nil ? ClaudeScreen.commandReply(snap.lines, command: command) : nil
                let shown = reply.flatMap { $0 != repliedBefore ? String($0.prefix(80)) : nil }
                let detail = shown.map { " (claude: \($0))" } ?? ""
                throw SlashCommandError(failure + detail, reason: .agentUIChanged).quoting(shown.map { [$0] } ?? [])
            }
            sleep(40)
            simulated += 40
        }
    }

    private func waitFor(_ needles: [String], bottom: Int?, timeoutMs: Int) throws -> Bool {
        try poll(timeoutMs: timeoutMs) { lines in
            guard let bottom else { return needles.contains { needle in lines.contains { $0.contains(needle) } } }
            // A fresh codex session lists commands as `/model - choose what model …` under "To get started"; with blank lines dropped that help text
            // is among the last lines above the input box. It is not the popup, so it does not count (measured 2026-10-22, codex 0.162.1).
            let shown = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !Runner.isCommandHelpLine($0) }
            let tail = Array(shown.suffix(bottom))
            return needles.contains { Runner.contains($0, in: tail) }
        }
    }

    /// A line of codex's command list in the welcome text (`/name - description`). Popup rows have no ` - ` after the name.
    static func isCommandHelpLine(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).range(of: #"^/[a-z][a-z-]* - "#, options: .regularExpression) != nil
    }

    /// Whether `needle` is in those lines. In a narrow pane one line wraps into two (codex at 38 columns: `/model  choose what model and` / `reasoning effort to use`
    /// — measured in a split pane of iTerm2 on 2026-10-12); also look in the text made by joining two neighboring lines.
    static func contains(_ needle: String, in lines: [String]) -> Bool {
        if lines.contains(where: { $0.contains(needle) }) { return true }
        func words(_ text: String) -> String { text.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ") }
        return zip(lines, lines.dropFirst()).contains { words($0 + " " + $1).contains(needle) }
    }

    /// Re-reads the screen until it satisfies `condition`. True if it does within the time.
    private func poll(timeoutMs: Int, _ condition: ([String]) -> Bool) throws -> Bool {
        let started = DispatchTime.now()
        var simulated = 0
        while true {
            guard let lines = io.screen() else {
                if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
                throw SlashCommandError(loc("Stopped: could not read the terminal screen."), reason: .screenUnreadable)
            }
            if condition(lines) { return true }
            let real = Int((DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000)
            let elapsed = max(real, simulated)
            if elapsed >= timeoutMs { return false }
            let delay = min(max(Runner.pollMs, io.nextFreshReadMs), max(1, timeoutMs - elapsed))
            sleep(delay)
            simulated += delay
        }
    }

    /// Reading the screen is cheap (under 1ms with Orca). Look often and briefly.
    static let pollMs = 30

    // MARK: picker

    /// Runs the cleanup steps and, if the picker closed and we are back at the input box, marks the failure as one that «backed out cleanly».
    private func aborted(_ abort: [Step], _ failure: String, reason: SlashCommandError.Reason = .agentUIChanged) throws -> SlashCommandError {
        // A failed target check sends nothing more and is the real reason the step failed.
        if let ioFailure = io.lastFailure { return SlashCommandError(ioFailure, reason: .targetMoved) }
        // A cleanup step that failed (a screen it could not read) ends here: the screen after it is not taken as a clean way back.
        do { try run(abort) } catch let stopped as SlashCommandError { return stopped } catch { return SlashCommandError(failure, reason: reason) }
        if let ioFailure = io.lastFailure { return SlashCommandError(ioFailure, reason: .targetMoved) }
        var error = SlashCommandError(failure, reason: reason)
        if let lines = io.screen(), !Picker.isOpen(lines),
           Readiness.claudePromptVisible(lines) || Readiness.codexComposerVisible(lines) {
            error.cleanlyAborted = true
        }
        return error
    }

    /// Puts the cursor on the `label` row. True on success.
    private func selectRow(label: String, via: String?, timeoutMs: Int) throws -> Bool {
        // Wait only until the list is drawn. If it is drawn and the row is not there, waiting longer will not make it appear.
        var rows: [Picker.Row] = []
        guard try poll(timeoutMs: timeoutMs, { lines in
            rows = Picker.rows(lines)
            return !rows.isEmpty
        }) else { return false }
        let found = Picker.index(of: label, in: rows) != nil
        // A family name ("opus") means the topmost row of that family. When the rows above are folded away, the row on screen may be an older
        // one (`Opus 5` under a folded `Opus 5.5`), so search from the top as a tall window would (pre-review 2026-11-28).
        let topFolded = (rows.first?.number ?? 1) > 1
        let exact = rows.contains { $0.label.lowercased() == label.lowercased() }
        if found, via == nil, topFolded, !exact {
            guard try scroll(to: label, timeoutMs: timeoutMs) else { return false }
            return try moveCursor(to: label, timeoutMs: timeoutMs)
        }
        guard found || (via.map { Picker.index(of: $0, in: rows) != nil } ?? false) else {
            // In a low window only one or two rows show and the rest are folded into `… +9 models` (measured 2026-10-11, claude at 90×14);
            // move the cursor one row at a time to find the row. If it is not found it is a failure as before (then the command approach is used).
            guard via == nil, let lines = io.screen(), Picker.hasHiddenRows(lines), try scroll(to: label, timeoutMs: timeoutMs) else { return false }
            return try moveCursor(to: label, timeoutMs: timeoutMs)
        }
        if !found, let via {
            guard try moveCursor(to: via, timeoutMs: timeoutMs) else { return false }
            try requireInFront()
            try io.sendCommit(.enter, expect: { $0.isPicker })
            let entered = try poll(timeoutMs: timeoutMs) { Picker.index(of: label, in: Picker.rows($0)) != nil }
            guard entered else { return false }
        }
        return try moveCursor(to: label, timeoutMs: timeoutMs)
    }

    /// Finds a row that is folded out of view: raises the cursor to the top (number 1), then goes down one row at a time to see whether the row appears on screen.
    /// Why from the top: names are matched by their beginning ("opus" → `Opus 5.5`), so several rows share the same beginning; the one picked in a tall window is the topmost of them.
    /// (Measured 2026-10-11: searching only downward from the current position picked the `Opus 5` below instead of `Opus 5.5`.)
    /// If it cannot reach the top, it does not search. It never sends the picking keys (Enter, s).
    private func scroll(to label: String, timeoutMs: Int) throws -> Bool {
        func cursor(_ lines: [String]) -> Int? { Picker.rows(lines).first(where: \.selected)?.number }
        func step(_ key: Key, from number: Int) throws -> Bool {
            try requireInFront()
            try io.sendNavigate(key)
            return try poll(timeoutMs: min(timeoutMs, 700)) { lines in cursor(lines).map { $0 != number } ?? false }
        }
        func read() throws -> [String] {
            guard let lines = io.screen() else {
                if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
                throw SlashCommandError(loc("Stopped: could not read the terminal screen."), reason: .screenUnreadable)
            }
            return lines
        }
        for _ in 0..<40 {
            guard let at = cursor(try read()), at > 1 else { break }
            guard try step(.up, from: at) else { break }
        }
        guard cursor(try read()) == 1 else { return false }
        var seen: Set<Int> = []
        for _ in 0..<40 {
            let lines = try read()
            if Picker.index(of: label, in: Picker.rows(lines)) != nil { return true }
            guard let at = cursor(lines), seen.insert(at).inserted else { return false }
            guard try step(.down, from: at) else { return false }
        }
        return false
    }

    /// Until the cursor is on the `label` row: read the cursor row from the screen, send up or down by the difference, and see that the cursor «has arrived».
    private func moveCursor(to label: String, timeoutMs: Int) throws -> Bool {
        for _ in 0..<4 {
            guard let lines = io.screen() else {
                if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
                throw SlashCommandError(loc("Stopped: could not read the terminal screen."), reason: .screenUnreadable)
            }
            let rows = Picker.rows(lines)
            guard let target = Picker.index(of: label, in: rows),
                  let cursor = rows.firstIndex(where: \.selected) else { return false }
            if target == cursor { return true }
            let key = target > cursor ? Key.down : Key.up
            try requireInFront()
            try io.sendNavigate(key, count: abs(target - cursor))
            // Recalculating before the screen catches up would move twice; move on after seeing it arrive.
            let arrived = try poll(timeoutMs: min(timeoutMs, 1000)) { lines in
                let now = Picker.rows(lines)
                guard let wanted = Picker.index(of: label, in: now) else { return false }
                return now.firstIndex(where: \.selected) == wanted
            }
            if arrived { return true }
        }
        return false
    }

    enum EffortOutcome {
        case set
        /// A model with no effort (Haiku). Carries the hint line on the screen as it is.
        case unsupported(String)
        case failed
    }

    /// Sets the effort line of the claude picker to `level`. One step per ←/→.
    /// Some versions wrap from the end to the other end (2.1.289) and some do not (2.1.296; measured 2026-10-13: going from `xhigh` to `high` it pressed only → and
    /// stopped at `max`, which failed). So go first toward where it should go, and if blocked there, go all the way to the other direction.
    private func setEffort(_ level: String, timeoutMs: Int) throws -> EffortOutcome {
        var current: String?
        var note: String?
        let shown = try poll(timeoutMs: timeoutMs) { lines in
            current = Picker.claudeEffort(lines)
            note = Picker.claudeEffortNote(lines)
            return current != nil || note != nil
        }
        guard shown else { return .failed }
        if current == nil, let note { return .unsupported(note.drop(while: { !$0.isLetter }).description) }
        let wanted = level.lowercased()
        enum Walk { case reached, blocked, lost }
        /// Goes one step at a time in one direction. `blocked` if it no longer moves (the end). `lost` if the effort line disappears from the screen: the picker closed or
        /// changed to another dialog, so no more arrows are sent after that (they would move the cursor in the text being typed or a selection in another dialog).
        func walk(_ key: Key) throws -> Walk {
            var presses = 0
            while let now = current, now != wanted {
                guard presses < 8 else { return .blocked }   // if it is not found after a full cycle, the model does not have that step
                try requireInFront()
                try io.sendNavigate(key)
                presses += 1
                var seen: String?
                let moved = try poll(timeoutMs: min(timeoutMs, 1000)) { lines in
                    seen = Picker.claudeEffort(lines)
                    return seen != nil && seen != now
                }
                guard let seen else { return .lost }
                current = seen
                if !moved { return .blocked }
            }
            return current == wanted ? .reached : .lost
        }
        let order = Picker.claudeEffortOrder
        var first = Key.right
        if let now = current, let from = order.firstIndex(of: now), let to = order.firstIndex(of: wanted), to < from { first = .left }
        switch try walk(first) {
        case .reached: return .set
        case .lost: return .failed
        case .blocked: return try walk(first == .right ? .left : .right) == .reached ? .set : .failed
        }
    }

    enum StepOutcome {
        case moved(String)
        /// Nothing was changed. If `atEdge`, it was already at the end step so there was nothing to change.
        /// `log` is the wording for the log file when `String` carries a row read from the screen.
        case stopped(String, atEdge: Bool = false, log: String? = nil)
    }

    /// Moves the effort of the claude picker by one row. At the end, pressing wraps to the other end, so it is not pressed at the end.
    private func stepEffort(up: Bool, timeoutMs: Int) throws -> StepOutcome {
        var current: String?
        var unsupported = false
        let shown = try poll(timeoutMs: timeoutMs) { lines in
            current = Picker.claudeEffort(lines)
            unsupported = Picker.claudeEffortUnsupported(lines)
            return current != nil || unsupported
        }
        guard shown, let now = current else {
            return .stopped(unsupported ? loc("The current model does not support effort.") : loc("Could not read the effort in the Claude Code picker."))
        }
        let order = Picker.claudeEffortOrder
        let edge = up ? order.last : order.first
        if now == edge { let end = SlashCommandError.alreadyAtEnd(up: up, level: now); return .stopped(end.message, atEdge: true, log: end.log) }
        try requireInFront()
        try io.sendNavigate(up ? .right : .left)
        var after: String?
        let moved = try poll(timeoutMs: min(timeoutMs, 1000)) { lines in
            after = Picker.claudeEffort(lines)
            return after != nil && after != now
        }
        guard moved, let after else {
            // Claude Code 2.1.296+ stops at a model's highest/lowest effort instead of wrapping around.
            if after == now {
                let end = SlashCommandError.alreadyAtEnd(up: up, level: now)
                return .stopped(end.message, atEdge: true, log: end.log)
            }
            return .stopped(loc("The effort in the Claude Code picker did not move."))
        }
        // In a model with few steps it wraps earlier than the end we know. If it crossed to the other side, put it back and report that it is the end.
        if let from = order.firstIndex(of: now), let to = order.firstIndex(of: after), (to > from) != up {
            try requireInFront()
            try io.sendNavigate(up ? .left : .right)
            _ = try poll(timeoutMs: min(timeoutMs, 1000)) { Picker.claudeEffort($0) == now }
            let end = SlashCommandError.alreadyAtEnd(up: up, level: now)
            return .stopped(end.message, atEdge: true, log: end.log)
        }
        return .moved(after)
    }

    /// In the codex effort list, puts the cursor on the row directly above the `(current)` row (effort down) or below it (effort up).
    /// The list has "More reasoning…" after Low … Extra high, and Max · Ultra are in the list below it.
    private func stepRow(up: Bool, timeoutMs: Int) throws -> StepOutcome {
        let more = "More reasoning"
        func edge(_ label: String) -> StepOutcome {
            let end = SlashCommandError.alreadyAtEnd(up: up, level: label)
            return .stopped(end.message, atEdge: true, log: end.log)
        }
        var rows: [Picker.Row] = []
        guard try poll(timeoutMs: timeoutMs, { lines in
            rows = Picker.rows(lines)
            return rows.contains(where: \.current)
        }), let current = rows.firstIndex(where: \.current) else {
            return .stopped(loc("Could not find the current value in the Codex effort list."))
        }
        let moreIndex = Picker.index(of: more, in: rows)
        let plain = rows.indices.filter { $0 != moreIndex }

        if current != moreIndex {
            // The current value is in this list (Low … Extra high).
            guard let at = plain.firstIndex(of: current) else { return .stopped(loc("Could not read the Codex effort list.")) }
            if !up {
                guard at > 0 else { return edge(rows[current].label) }
                return try moveCursor(to: rows[plain[at - 1]].label, timeoutMs: timeoutMs) ? .moved(rows[plain[at - 1]].label) : .stopped(loc("Could not move the cursor in the Codex effort list."))
            }
            if at + 1 < plain.count {
                return try moveCursor(to: rows[plain[at + 1]].label, timeoutMs: timeoutMs) ? .moved(rows[plain[at + 1]].label) : .stopped(loc("Could not move the cursor in the Codex effort list."))
            }
            // This is the last of this list; the next step is the first row below More reasoning….
            guard moreIndex != nil else { return edge(rows[current].label) }
            guard try moveCursor(to: more, timeoutMs: timeoutMs) else { return .stopped(loc("Could not move the cursor in the Codex effort list.")) }
            try requireInFront()
            try io.sendCommit(.enter, expect: { $0.isPicker })
            var inner: [Picker.Row] = []
            guard try poll(timeoutMs: timeoutMs, { lines in
                inner = Picker.rows(lines)
                return Picker.open(lines)?.header.hasPrefix("Advanced Reasoning") == true && !inner.isEmpty
            }), let first = inner.first else { return .stopped(loc("The Codex \"More reasoning\" list did not open.")) }
            return try moveCursor(to: first.label, timeoutMs: timeoutMs) ? .moved(first.label) : .stopped(loc("Could not move the cursor in the Codex effort list."))
        }

        // The current value is below More reasoning… (Max · Ultra).
        guard try moveCursor(to: more, timeoutMs: timeoutMs) else { return .stopped(loc("Could not move the cursor in the Codex effort list.")) }
        try requireInFront()
        try io.sendCommit(.enter, expect: { $0.isPicker })
        var inner: [Picker.Row] = []
        guard try poll(timeoutMs: timeoutMs, { lines in
            inner = Picker.rows(lines)
            return Picker.open(lines)?.header.hasPrefix("Advanced Reasoning") == true && inner.contains(where: \.current)
        }), let at = inner.firstIndex(where: \.current) else { return .stopped(loc("Could not find the current value in the Codex \"More reasoning\" list.")) }
        if up {
            guard at + 1 < inner.count else { return edge(inner[at].label) }
            return try moveCursor(to: inner[at + 1].label, timeoutMs: timeoutMs) ? .moved(inner[at + 1].label) : .stopped(loc("Could not move the cursor in the Codex effort list."))
        }
        if at > 0 {
            return try moveCursor(to: inner[at - 1].label, timeoutMs: timeoutMs) ? .moved(inner[at - 1].label) : .stopped(loc("Could not move the cursor in the Codex effort list."))
        }
        // This is the first row of the lower list; one step down is the last row of the outer list (Extra high).
        guard let last = plain.last else { return edge(inner[at].label) }
        try requireInFront()
        try io.sendCancel(.escape, expect: { $0.isPicker })
        guard try poll(timeoutMs: timeoutMs, { Picker.open($0)?.header.hasPrefix("Select Reasoning Level") == true }) else {
            return .stopped(loc("Could not get back to the Codex effort list."))
        }
        return try moveCursor(to: rows[last].label, timeoutMs: timeoutMs) ? .moved(rows[last].label) : .stopped(loc("Could not move the cursor in the Codex effort list."))
    }

    /// Waits until the picker closes and the input box is visible again.
    enum InputOutcome { case ready, declined, timedOut }

    private func waitForInput(agent: Agent, acceptSwitchTo: [String], fresh: Bool, timeoutMs: Int) throws -> InputOutcome {
        func draft(_ snap: ScreenSnapshot) -> String {
            snap.draft ?? ClaudeScreen.promptText(snap.lines) ?? ""
        }
        let draftBefore = agent == .claude ? (initial.map(draft) ?? "") : ""
        let started = DispatchTime.now()
        var simulated = 0
        var accepted = false
        var awaiting = false
        var deadline = timeoutMs
        var firstRead = true
        while true {
            let snapshot = firstRead && fresh ? freshSnapshot() : io.snapshot()
            firstRead = false
            guard let snap = snapshot else {
                if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
                throw SlashCommandError(loc("Stopped: could not read the terminal screen."), reason: .screenUnreadable)
            }
            let draftBack = draftBefore.isEmpty || !draft(snap).isEmpty
            if !Picker.isOpen(snap.lines), Readiness.inputVisible(agent: agent, screen: snap.lines), draftBack { return .ready }
            if !accepted, try acceptSwitch(snap.lines, to: acceptSwitchTo) { accepted = true }
            // If it is a confirmation dialog we decided not to accept, tell the user and wait until they choose.
            let asking = ClaudeScreen.switchPrompt(snap.lines)
            if !accepted, !awaiting, let asking {
                awaiting = true
                onAwaitingUser?(asking)
                deadline = Runner.awaitUserMs
            }
            // If the confirmation dialog went away and the picker is visible again, the user chose "No, go back".
            if awaiting, asking == nil, Picker.isOpen(snap.lines) { return .declined }
            let real = Int((DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000)
            let elapsed = max(real, simulated)
            if elapsed >= deadline { return .timedOut }
            let delay = min(max(Runner.pollMs, io.nextFreshReadMs), max(1, deadline - elapsed))
            sleep(delay)
            simulated += delay
        }
    }

    /// Presses Esc only while the picker is visible. Re-reads the screen after each press.
    private func closePicker() throws {
        for _ in 0..<4 {
            if let reason = io.lastFailure { throw SlashCommandError(reason, reason: .targetMoved) }
            guard let lines = io.screen() else {
                if let failure = io.lastFailure { throw SlashCommandError(failure, reason: .targetMoved) }
                throw SlashCommandError(loc("Stopped: could not read the terminal screen."), reason: .screenUnreadable)
            }
            let before = Picker.rows(lines)
            if before.isEmpty {
                // A picker with its bottom hint line cut off is also a picker: in a low window, when the effort description gets long (`Max` adds two more lines), the hint line
                // is pushed off the screen (measured 2026-10-13: in a 16-line window we ended with a picker left open that way). If the header and cursor row are visible, close it.
                guard let header = Picker.headers.first(where: { Picker.clipped(lines, header: $0) }) else { return }
                try requireInFront()
                try io.sendCancel(.escape, expect: { $0.isPicker })
                _ = try poll(timeoutMs: 800) { !Picker.clipped($0, header: header) }
                continue
            }
            try requireInFront()
            try io.sendCancel(.escape, expect: { $0.isPicker })
            _ = try poll(timeoutMs: 800) { Picker.rows($0) != before }
        }
    }

    /// Lines on screen starting with `prefix` (top to bottom). The leading `•` (codex) or `⎿` (claude) is stripped.
    static func matching(_ lines: [String], prefix: String) -> [String] {
        lines.compactMap { line in
            var text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("•") || text.hasPrefix("⎿") { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
            return text.hasPrefix(prefix) ? text : nil
        }
    }

    /// Whether a line is new since `before`: the count increased or the last line differs.
    static func isNew(_ now: [String], since before: [String]) -> Bool {
        !now.isEmpty && (now.count > before.count || now.last != before.last)
    }
}
