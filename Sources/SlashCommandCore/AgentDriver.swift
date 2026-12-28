import Foundation

/// Result produced by an `AgentDriver` switching operation.
public struct DriverOutcome: Sendable {
    public let confirmations: [String]
    public let warning: String?
    public let pendingRestore: DefaultsSnapshot?

    public init(confirmations: [String], warning: String?, pendingRestore: DefaultsSnapshot? = nil) {
        self.confirmations = confirmations
        self.warning = warning
        self.pendingRestore = pendingRestore
    }
}

/// Dependencies supplied by `Switcher` to an `AgentDriver`.
public struct DriverEnv {
    public let switcher: Switcher
    public let target: Target
    public let slot: Slot?
    public let sleep: (Int) -> Void
    public let deferFinalCheck: Bool
    public let onPickerBackout: () -> Void

    public var config: SlashCommandConfig { switcher.config }
}

/// How `slashcommand run` lists, resolves, and launches a new session for an agent.
public struct LaunchSpec: Sendable {
    public let listing: [String]?
    public let resolve: @Sendable (AgentPreset, String, [String: String]) throws -> Launch.Resolved
    public let command: @Sendable (AgentPreset, String?, [String]) -> [String]

    public init(listing: [String]?,
                resolve: @escaping @Sendable (AgentPreset, String, [String: String]) throws -> Launch.Resolved,
                command: @escaping @Sendable (AgentPreset, String?, [String]) -> [String]) {
        self.listing = listing
        self.resolve = resolve
        self.command = command
    }
}

/// Registry interface for a supported coding agent.
/// Each driver wraps its existing detection, grammar, switching, confirmation parsing, launch command, and tested versions.
public protocol AgentDriver {
    static var agent: Agent { get }
    static var displayName: String { get }
    static var grammar: any AgentGrammar { get }
    static func matches(commandLine: String) -> Bool
    static func matches(arguments: [String], executable: String) -> Bool
    static func inputVisible(_ screen: [String]) -> Bool
    static func apply(_ preset: AgentPreset, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome
    static func stepEffort(up: Bool, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome
    static func summarize(_ confirmations: [String]) -> (model: String?, effort: String?, effortKnown: Bool)
    static var launch: LaunchSpec { get }
    static var testedVersions: [String] { get }
}

public extension AgentDriver {
    static func matches(arguments: [String], executable: String) -> Bool {
        matches(commandLine: arguments.joined(separator: " "))
    }
}

/// Central registry of all supported coding agents.
public enum Agents {
    public static let all: [any AgentDriver.Type] = [
        ClaudeDriver.self,
        CodexDriver.self,
        GrokDriver.self,
        AntigravityDriver.self,
        OpenCodeDriver.self,
    ]

    public static func driver(for agent: Agent) -> any AgentDriver.Type {
        guard let found = all.first(where: { $0.agent == agent }) else {
            preconditionFailure("No AgentDriver registered for \(agent.rawValue)")
        }
        return found
    }

    /// Display names of all registered drivers joined with ` · ` for user-facing refusal sentences.
    public static var displayList: String {
        all.map { $0.displayName }.joined(separator: " · ")
    }
}

// MARK: - Shared summary helper

private func summaryHead(_ text: Substring, cuts: [String]) -> String {
    var out = String(text)
    for cut in cuts { if let range = out.range(of: cut) { out = String(out[..<range.lowerBound]) } }
    return out.trimmingCharacters(in: .whitespaces)
}

// MARK: - ClaudeDriver

public struct ClaudeDriver: AgentDriver {
    public static let agent: Agent = .claude
    public static let displayName = "Claude Code"
    public static var grammar: any AgentGrammar { ClaudeGrammar() }
    public static let testedVersions = ["2.1.283", "2.1.288", "2.1.289", "2.1.291", "2.1.292", "2.1.296", "2.1.334", "2.1.335", "2.1.337", "2.1.340", "2.1.341", "2.1.345", "2.1.358"]

    public static func matches(commandLine: String) -> Bool {
        guard let first = commandLine.split(separator: " ").first else { return false }
        let name = first.split(separator: "/").last.map(String.init) ?? ""
        return name == "claude" || first.contains("/claude/versions/")
    }

    public static func inputVisible(_ screen: [String]) -> Bool {
        Readiness.claudePromptVisible(screen)
    }

    public static var launch: LaunchSpec {
        LaunchSpec(
            listing: nil,
            resolve: { preset, _, _ in Launch.Resolved(model: preset.model, note: nil) },
            command: { preset, _, extra in ["claude", "--model", preset.model, "--effort", preset.effort] + extra }
        )
    }

    public static func summarize(_ confirmations: [String]) -> (model: String?, effort: String?, effortKnown: Bool) {
        var model: String?
        var effort: String?
        var effortKnown = true
        for line in confirmations {
            if line.hasPrefix("Effort not supported") { effortKnown = false; continue }
            let text = line.trimmingCharacters(in: .whitespaces) + " "
            if text.hasPrefix("Set model to ") {
                let rest = text.dropFirst("Set model to ".count)
                model = summaryHead(rest, cuts: [" for this session", " and ", " with ", " ("])
                if let with = rest.range(of: " with "), let end = rest[with.upperBound...].range(of: " effort") {
                    effort = String(rest[with.upperBound..<end.lowerBound])
                }
            } else if text.hasPrefix("Kept model as ") {
                model = summaryHead(text.dropFirst("Kept model as ".count), cuts: [" with ", " ("])
            } else if text.hasPrefix("Set effort level to ") {
                effort = summaryHead(text.dropFirst("Set effort level to ".count), cuts: [" (", ":"])
                effortKnown = true
            }
        }
        return (model, effort, effortKnown)
    }

    public static func apply(_ preset: AgentPreset, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome {
        let picker = Plans.claudePicker(modelLabel: ClaudeModels.rowLabel(preset.model), effort: preset.effort,
                                        saveAsDefault: !env.config.keepDefaults, acceptSwitch: env.config.acceptSwitchPrompt)
        let fallback = Plans.claude(preset, acceptSwitch: env.config.acceptSwitchPrompt)
        let first = try env.switcher.readyScreen(io, target: env.target)

        if io.screenLagMs > 0, env.target.defaultsAreLocal || !env.config.keepDefaults {
            try env.switcher.requireRestorableDefaults(env.target)
            return try env.switcher.applyClaudeCommands(fallback, io: io, target: env.target, screen: first,
                                                        sleep: env.sleep, deferFinalCheck: env.deferFinalCheck)
        }
        do {
            var asked = false
            var runner = Runner(io: io, sleep: env.sleep, initial: first)
            runner.onAwaitingUser = { model in asked = true; env.switcher.onAwaitingUser?(model) }
            runner.stillInFront = { env.switcher.stillInFront(env.target) }
            let confirmations = try runner.run(picker)
            if asked, !confirmations.contains(where: { $0.hasPrefix("Set model to") }) { throw Runner.declined() }
            return DriverOutcome(confirmations: confirmations, warning: nil)
        } catch let error as SlashCommandError where error.cleanlyAborted {
            env.onPickerBackout()
            env.switcher.trace?.mark("command instead of picker (\(error.logDescription))")
        }
        try env.switcher.requireRestorableDefaults(env.target)
        return try env.switcher.applyClaudeCommands(fallback, io: io, target: env.target,
                                                    screen: try env.switcher.readyScreen(io, target: env.target),
                                                    sleep: env.sleep, deferFinalCheck: env.deferFinalCheck)
    }

    public static func stepEffort(up: Bool, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome {
        let first = try env.switcher.readyScreen(io, target: env.target)
        let steps = Plans.claudeEffortStep(up: up, saveAsDefault: !env.config.keepDefaults, acceptSwitch: env.config.acceptSwitchPrompt)
        var asked = false
        var runner = Runner(io: io, sleep: env.sleep, initial: first)
        runner.onAwaitingUser = { value in asked = true; env.switcher.onAwaitingUser?(value) }
        runner.stillInFront = { env.switcher.stillInFront(env.target) }
        let confirmations = try runner.run(steps)
        if asked, !confirmations.contains(where: { $0.hasPrefix("Set model to") }) {
            throw Runner.declined()
        }
        return DriverOutcome(confirmations: confirmations, warning: nil)
    }
}

// MARK: - CodexDriver

public struct CodexDriver: AgentDriver {
    public static let agent: Agent = .codex
    public static let displayName = "Codex"
    public static var grammar: any AgentGrammar { CodexGrammar() }
    public static let testedVersions = ["0.156.0", "0.160.0", "0.160.1", "0.162.0", "0.172.0", "0.173.0", "0.174.0", "0.175.0", "0.180.0"]

    public static func matches(commandLine: String) -> Bool {
        guard let first = commandLine.split(separator: " ").first else { return false }
        let name = first.split(separator: "/").last.map(String.init) ?? ""
        return name == "codex"
    }

    public static func inputVisible(_ screen: [String]) -> Bool {
        Readiness.codexComposerVisible(screen)
    }

    public static var launch: LaunchSpec {
        LaunchSpec(
            listing: nil,
            resolve: { preset, _, _ in Launch.Resolved(model: preset.model, note: nil) },
            command: { preset, _, extra in ["codex", "-m", preset.model, "-c", "model_reasoning_effort=\"\(preset.effort)\""] + extra }
        )
    }

    public static func summarize(_ confirmations: [String]) -> (model: String?, effort: String?, effortKnown: Bool) {
        var model: String?
        var effort: String?
        for line in confirmations {
            let text = line.trimmingCharacters(in: .whitespaces) + " "
            if text.hasPrefix("Model changed to ") {
                let words = summaryHead(text.dropFirst("Model changed to ".count), cuts: [" for this session"]).split(separator: " ")
                if words.count == 2 { model = String(words[0]); effort = String(words[1]) }
            }
        }
        return (model, effort, true)
    }

    public static func apply(_ preset: AgentPreset, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome {
        let selection = try env.switcher.codexModels().selection(of: preset)
        let steps = Plans.codex(modelIndex: selection.modelIndex, displayName: selection.displayName,
                                effortLabel: selection.effortLabel)
        let first = try env.switcher.readyScreen(io, target: env.target)
        if let draft = first.draft, draft.contains("\n") {
            throw SlashCommandError(loc("Not switched: there is a multi-line draft in the Codex input box. Send or clear it, then press again."), reason: .draftBlocks)
        }
        var runner = Runner(io: io, sleep: env.sleep, initial: first)
        runner.onAwaitingUser = env.switcher.onAwaitingUser
        runner.stillInFront = { env.switcher.stillInFront(env.target) }
        let confirmations = try runner.run(steps)
        return DriverOutcome(confirmations: confirmations, warning: nil)
    }

    public static func stepEffort(up: Bool, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome {
        let first = try env.switcher.readyScreen(io, target: env.target)
        if let draft = first.draft, draft.contains("\n") {
            throw SlashCommandError(loc("Nothing was changed: there is a multi-line draft in the Codex input box. Send or clear it, then press again."), reason: .draftBlocks)
        }
        let steps = Plans.codexEffortStep(up: up)
        var runner = Runner(io: io, sleep: env.sleep, initial: first)
        runner.onAwaitingUser = env.switcher.onAwaitingUser
        runner.stillInFront = { env.switcher.stillInFront(env.target) }
        let confirmations = try runner.run(steps)
        return DriverOutcome(confirmations: confirmations, warning: nil)
    }
}

// MARK: - GrokDriver conformance

extension GrokDriver: AgentDriver {
    public static let agent: Agent = .grok
    public static let displayName = "Grok"
    public static var grammar: any AgentGrammar { GrokGrammar() }
    public static let testedVersions = ["1.0.46", "1.0.50", "2.0.9", "2.0.15", "2.0.25"]

    public static func matches(commandLine: String) -> Bool {
        guard let first = commandLine.split(separator: " ").first else { return false }
        let name = first.split(separator: "/").last.map(String.init) ?? ""
        if name == "grok" { return true }
        if name == "cursor-agent" || name == "agent" { return AgentProcesses.cursorAgentIsGrok(String(first)) }
        return false
    }

    public static func matches(arguments: [String], executable: String) -> Bool {
        if let first = arguments.first,
           ["cursor-agent", "agent"].contains(first.split(separator: "/").last.map(String.init) ?? ""),
           !executable.isEmpty {
            return AgentProcesses.isGrokHost(executable)
        }
        return matches(commandLine: arguments.joined(separator: " "))
    }

    public static func inputVisible(_ screen: [String]) -> Bool {
        GrokScreen.idle(screen)
    }

    public static var launch: LaunchSpec {
        LaunchSpec(
            listing: nil,
            resolve: { preset, _, _ in Launch.Resolved(model: preset.model, note: nil) },
            command: { preset, _, extra in ["grok", "-m", preset.model, "--reasoning-effort", preset.effort] + extra }
        )
    }

    public static func summarize(_ confirmations: [String]) -> (model: String?, effort: String?, effortKnown: Bool) {
        var model: String?
        var effort: String?
        var effortKnown = true
        for line in confirmations {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("Using ") {
                let label = String(text.dropFirst("Using ".count)).trimmingCharacters(in: .whitespaces)
                let (name, level) = GrokScreen.parse(label: label)
                model = name
                effort = level
                if level == nil { effortKnown = false }
            }
        }
        return (model, effort, effortKnown)
    }

    public static func apply(_ preset: AgentPreset, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome {
        try env.switcher.requireRestorableDefaults(env.target)
        try env.switcher.requireInFront(env.target)
        let outcome = try GrokDriver(io: io, sleep: env.sleep, models: env.switcher.grokModels(),
                                     defaults: env.switcher.grokDefaults, keepDefaults: env.config.keepDefaults,
                                     stillInFront: { env.switcher.stillInFront(env.target) }).apply(preset)
        return DriverOutcome(confirmations: outcome.confirmations, warning: outcome.warning)
    }

    public static func stepEffort(up: Bool, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome {
        try env.switcher.requireRestorableDefaults(env.target)
        try env.switcher.requireInFront(env.target)
        let outcome = try GrokDriver(io: io, sleep: env.sleep, models: env.switcher.grokModels(),
                                     defaults: env.switcher.grokDefaults, keepDefaults: env.config.keepDefaults,
                                     stillInFront: { env.switcher.stillInFront(env.target) }).stepEffort(up: up)
        return DriverOutcome(confirmations: outcome.confirmations, warning: outcome.warning)
    }
}

// MARK: - AntigravityDriver conformance

extension AntigravityDriver: AgentDriver {
    public static let agent: Agent = .antigravity
    public static let displayName = "Antigravity"
    public static var grammar: any AgentGrammar { AntigravityGrammar() }
    public static let testedVersions = ["1.3.1", "1.3.3", "1.4.5", "1.5.20", "1.5.23", "1.5.24", "1.6.4"]

    public static func matches(commandLine: String) -> Bool {
        guard let first = commandLine.split(separator: " ").first else { return false }
        let name = first.split(separator: "/").last.map(String.init) ?? ""
        if name == "agy" { return true }
        return name == "antigravity" && !first.contains(".app/")
    }

    public static func inputVisible(_ screen: [String]) -> Bool {
        AgyScreen.idle(screen)
    }

    public static var launch: LaunchSpec {
        LaunchSpec(
            listing: ["agy", "models"],
            resolve: { preset, output, _ in
                let rows = Launch.antigravityRows(listing: output)
                let wantedKey = Launch.key(preset.model)
                var named = rows.filter { Launch.key($0.name) == wantedKey }
                if named.isEmpty, let alias = AgyScreen.renamedModelAliases[wantedKey] {
                    let aliased = rows.filter { Launch.key($0.name) == alias }
                    if Set(aliased.map { Launch.key($0.name) }).count == 1 {
                        named = aliased
                    }
                }
                if named.isEmpty, wantedKey == "orchestrator",
                   let defaultOrchestrator = rows.first(where: { $0.id == "gemini-pro-orchestrator" }) {
                    named = [defaultOrchestrator]
                }
                guard !named.isEmpty else { throw SlashCommandError(loc("'%@' is not in the Antigravity model list.", preset.model), reason: .presetInvalid) }
                func effortKey(_ text: String) -> String { let k = Launch.key(text); return k == "extrahigh" ? "xhigh" : k }
                if let row = named.first(where: { $0.effort.map(effortKey) == effortKey(preset.effort) }) ?? (named.count == 1 && named[0].effort == nil ? named[0] : nil) {
                    return Launch.Resolved(model: row.id, note: nil)
                }
                let available = named.compactMap(\.effort).joined(separator: ", ")
                throw SlashCommandError(loc("Antigravity '%@' has no effort '%@' (%@).", preset.model, preset.effort, available), reason: .presetInvalid)
            },
            command: { _, model, extra in
                ["agy"] + (model.map { ["--model", $0] } ?? []) + extra
            }
        )
    }

    public static func summarize(_ confirmations: [String]) -> (model: String?, effort: String?, effortKnown: Bool) {
        var model: String?
        var effort: String?
        var effortKnown = true
        let efforts: Set<String> = ["minimal", "low", "medium", "high", "xhigh", "extrahigh", "max", "none", "ultra"]
        for line in confirmations {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("Model set to "), !text.contains(" for this session"), !text.contains(" and saved") {
                let rest = String(text.dropFirst("Model set to ".count)).trimmingCharacters(in: .whitespaces)
                if let open = rest.lastIndex(of: "("), rest.hasSuffix(")") {
                    let inside = String(rest[rest.index(after: open)..<rest.index(before: rest.endIndex)])
                    if efforts.contains(Launch.key(inside)) {
                        model = String(rest[..<open]).trimmingCharacters(in: .whitespaces)
                        effort = inside
                    } else {
                        model = rest
                        effortKnown = false
                    }
                } else {
                    model = rest
                    effortKnown = false
                }
            }
        }
        return (model, effort, effortKnown)
    }

    public static func apply(_ preset: AgentPreset, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome {
        try env.switcher.requireRestorableDefaults(env.target)
        try env.switcher.requireInFront(env.target)
        let outcome = try AntigravityDriver(io: io, sleep: env.sleep,
                                            defaults: env.switcher.antigravityDefaults, keepDefaults: env.config.keepDefaults,
                                            stillInFront: { env.switcher.stillInFront(env.target) }).apply(preset)
        return DriverOutcome(confirmations: outcome.confirmations, warning: outcome.warning)
    }

    public static func stepEffort(up: Bool, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome {
        try env.switcher.requireRestorableDefaults(env.target)
        try env.switcher.requireInFront(env.target)
        let outcome = try AntigravityDriver(io: io, sleep: env.sleep,
                                            defaults: env.switcher.antigravityDefaults, keepDefaults: env.config.keepDefaults,
                                            stillInFront: { env.switcher.stillInFront(env.target) }).stepEffort(up: up)
        return DriverOutcome(confirmations: outcome.confirmations, warning: outcome.warning)
    }
}

// MARK: - OpenCodeDriver conformance

extension OpenCodeDriver: AgentDriver {
    public static let agent: Agent = .opencode
    public static let displayName = "OpenCode"
    public static var grammar: any AgentGrammar { OpenCodeGrammar() }
    public static let testedVersions = ["1.18.35", "1.19.6", "2.0.25", "2.4.3", "2.4.4", "2.5.1"]

    public static func matches(commandLine: String) -> Bool {
        guard let first = commandLine.split(separator: " ").first else { return false }
        let name = first.split(separator: "/").last.map(String.init) ?? ""
        return name == "opencode"
    }

    public static func inputVisible(_ screen: [String]) -> Bool {
        OpenCodeScreen.idle(screen)
    }

    public static var launch: LaunchSpec {
        LaunchSpec(
            listing: ["opencode", "models", "--verbose"],
            resolve: { preset, output, providerNames in
                var rows: [(id: String, name: String, provider: String, variants: [String])] = []
                let lines = output.components(separatedBy: "\n")
                var index = 0
                while index < lines.count {
                    let id = lines[index]
                    index += 1
                    guard id.contains("/"), !id.contains(" "), index < lines.count, lines[index] == "{" else { continue }
                    var body: [String] = []
                    while index < lines.count {
                        body.append(lines[index])
                        index += 1
                        if body.last == "}" { break }
                    }
                    guard let object = (try? JSONSerialization.jsonObject(with: Data(body.joined(separator: "\n").utf8))) as? [String: Any],
                          let name = object["name"] as? String else { continue }
                    let provider = (object["providerID"] as? String) ?? String(id.split(separator: "/")[0])
                    rows.append((id, name, provider, ((object["variants"] as? [String: Any]) ?? [:]).keys.sorted()))
                }
                let wanted = Launch.key(preset.model)
                var found = rows.filter { row in
                    [providerNames[row.provider], row.provider].compactMap { $0 }.contains { Launch.key(row.name) + Launch.key($0) == wanted }
                }
                if found.isEmpty {
                    let byName = rows.filter { Launch.key($0.name) == wanted }
                    if byName.count == 1 { found = byName }
                }
                guard let row = found.first else { throw SlashCommandError(loc("'%@' is not in the OpenCode model list.", preset.model), reason: .presetInvalid) }
                let note = loc("OpenCode has no option to set the variant when it opens: it opens with this model and whichever variant the model used last. Use the shortcut afterwards to set '%@'.", preset.effort)
                return Launch.Resolved(model: row.id, note: note)
            },
            command: { _, model, extra in
                ["opencode"] + (model.map { ["--model", $0] } ?? []) + extra
            }
        )
    }

    public static func summarize(_ confirmations: [String]) -> (model: String?, effort: String?, effortKnown: Bool) {
        var model: String?
        var effort: String?
        var effortKnown = true
        for line in confirmations {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("Using ") {
                let label = String(text.dropFirst("Using ".count)).trimmingCharacters(in: .whitespaces)
                let dotted = label.components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespaces) }
                let (name, level) = dotted.count == 2 ? (dotted[0], Optional(dotted[1])) : GrokScreen.parse(label: label)
                model = name
                effort = level
                if level == nil { effortKnown = false }
            }
        }
        return (model, effort, effortKnown)
    }

    public static func apply(_ preset: AgentPreset, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome {
        try env.switcher.requireRestorableDefaults(env.target)
        try env.switcher.requireInFront(env.target)
        let outcome = try OpenCodeDriver(io: io, sleep: env.sleep,
                                         defaults: try env.switcher.openCodeDefaults(for: env.target),
                                         keepDefaults: env.config.keepDefaults,
                                         stillInFront: { env.switcher.stillInFront(env.target) }).apply(preset)
        return DriverOutcome(confirmations: outcome.confirmations, warning: outcome.warning)
    }

    public static func stepEffort(up: Bool, io: TerminalIO, env: DriverEnv) throws -> DriverOutcome {
        try env.switcher.requireRestorableDefaults(env.target)
        try env.switcher.requireInFront(env.target)
        let outcome = try OpenCodeDriver(io: io, sleep: env.sleep,
                                         defaults: try env.switcher.openCodeDefaults(for: env.target),
                                         keepDefaults: env.config.keepDefaults,
                                         stillInFront: { env.switcher.stillInFront(env.target) }).stepEffort(up: up)
        return DriverOutcome(confirmations: outcome.confirmations, warning: outcome.warning)
    }
}
