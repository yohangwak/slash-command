import Foundation
import SlashCommandCore

let usage = """
slashcommand — switch the model and effort of the agent in the frontmost terminal to a preset

  slashcommand apply <number> [target] [--trace]   apply a preset (--trace: time per step)
  slashcommand effort <up|down> [target] [--trace]   keep the model, move the effort one level
  slashcommand run <number> <claude|codex|grok|antigravity|opencode> [--dry-run] [args…]   open a new session in this terminal with that preset
                                       (OpenCode 2 cannot be told the model when it opens: it is opened, then switched in this terminal)
  slashcommand where                   the frontmost terminal and its agent
  slashcommand probe-orca [--seconds N]  record when Orca's "visible terminal" signals change, on one clock (for testing; sends nothing)
  slashcommand doctor [target] [--screen [--lines N]] [--dump file.json]  check the target, screen reading and input box (sends nothing)
  slashcommand list                    the presets
  slashcommand plan <number> <claude|codex>   print the keys that would be sent (runs nothing)
  slashcommand path                    where the presets file is

target (default: the frontmost terminal of the frontmost app):
  --orca <handle> [--agent <agent>]
  --ghostty <terminal id> --agent <agent>
  --bundle <bundle id>   as if that app were the frontmost one (the path a hotkey takes)
also found as the frontmost terminal: iTerm2, WezTerm, kitty (remote control on), and tmux inside any of them. Or name one:
  --tmux <pane> [--tmux-socket <name or path>] --agent <agent>
  --kitty <window id> --kitty-socket unix:/path --agent <agent>
  --wezterm <pane id> [--wezterm-socket <path>] --agent <agent>
  --iterm <session unique id> --agent <agent>
agents: claude · codex · grok · antigravity · opencode

Output of this tool is in English; the sentences an agent switch reports follow the system language.
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("slashcommand: \(message)\n".utf8))
    exit(1)
}

func value(after flag: String, in args: [String]) -> String? {
    guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return nil }
    return args[index + 1]
}

/// Announce just before the Automation consent prompt appears. It waits for the answer, so this keeps it from looking stuck.
func noteAutomationPrompt() {
    FileHandle.standardError.write(Data("macOS is asking whether this terminal may control that app — answer the prompt…\n".utf8))
}

func explicitTarget(_ args: [String]) throws -> Target? {
    // `--bundle <bundle id>`: find the target as if that app were frontmost, the same path the hotkey takes (for testing over ssh).
    if let bundle = value(after: "--bundle", in: args) {
        #if os(macOS)
        try AutomationConsent.ensure(bundleID: bundle, appName: bundle, willAsk: noteAutomationPrompt)
        return try Detector.target(bundleID: bundle, appName: bundle)
        #else
        throw SlashCommandError(loc("This is not supported on this operating system yet."), reason: .unsupportedApp)
        #endif
    }
    #if os(Windows)
    if let app = value(after: "--app", in: args) { return try Detector.target(app: app) }
    if let id = value(after: "--console", in: args) {
        guard let pid = Int32(id), pid > 0, let agent = value(after: "--agent", in: args).flatMap(Agent.init(rawValue:)) else {
            throw SlashCommandError(loc("Use --console with a positive process ID and --agent <agent>."), reason: .presetInvalid)
        }
        return try Detector.windowsConsoleExplicit(pid: pid, agent: agent)
    }
    #endif
    let orca = value(after: "--orca", in: args)
    let ghostty = value(after: "--ghostty", in: args)
    let named = value(after: "--agent", in: args).flatMap(Agent.init(rawValue:))
    // Test-stage terminal: the target must be specified directly, and so must the agent.
    let more: [(String, (String) -> TerminalHost?)] = [
        ("--tmux", { .tmux(socket: value(after: "--tmux-socket", in: args), pane: $0) }),
        ("--kitty", { id in value(after: "--kitty-socket", in: args).map { .kitty(socket: $0, window: id) } }),
        ("--wezterm", { .wezterm(socket: value(after: "--wezterm-socket", in: args), pane: $0) }),
        ("--iterm", { .iterm(sessionID: $0) }),
    ]
    for (flag, make) in more {
        guard let id = value(after: flag, in: args) else { continue }
        guard let host = make(id) else { fail("--kitty needs --kitty-socket unix:/path.") }
        guard let named else { fail("\(flag) needs --agent <agent>.") }
        #if os(Windows)
        if flag == "--wezterm" { return try Detector.windowsWezTermExplicit(pane: id, agent: named, socket: value(after: "--wezterm-socket", in: args)) }
        #endif
        return Target(host: host, agent: named, label: id)
    }
    guard orca != nil || ghostty != nil else { return nil }
    if let orca {
        #if os(macOS) || os(Windows)
        guard let local = OrcaState.runsHere(payload: try Detector.orcaTerminals(), handle: orca) else {
            throw SlashCommandError("Could not identify the requested Orca terminal in the terminal list.", reason: .noAgent)
        }
        #if os(macOS)
        if local, let inside = try Detector.orcaTmux(handle: orca) { return inside }
        #else
        _ = try Detector.orcaTmux(handle: orca)
        #endif
        guard let agent = named ?? (local ? Detector.orcaAgent(handle: orca) : nil) else {
            throw SlashCommandError("Cannot tell which agent the target runs. Add --agent <agent>.", reason: .noAgent)
        }
        var target = Target(host: .orca(handle: orca), agent: agent, label: orca)
        target.defaultsAreLocal = local
        return target
        #else
        throw SlashCommandError(loc("This is not supported on this operating system yet."), reason: .unsupportedApp)
        #endif
    }
    guard let ghostty, let agent = named else {
        throw SlashCommandError("Cannot tell which agent the target runs. Add --agent <agent>.", reason: .noAgent)
    }
    return Target(host: .ghostty(terminalID: ghostty), agent: agent, label: ghostty)
}

/// Starts this program separately with those arguments. With `wait`, it is started with `--detach` and waited on: that process starts the real worker again and
/// exits right away, so the worker does not remain a child of us (the process that will turn into the agent).
func spawnDetached(_ arguments: [String], wait: Bool = true) throws {
    guard let executable = Bundle.main.executableURL else { throw SlashCommandError("could not find this program's own path", reason: .ioFailed) }
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments + (wait ? ["--detach"] : [])
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    if wait { process.waitUntilExit() }
}

func describe(_ step: Step) -> String {
    switch step {
    case .text(let text): return "type    \(text.debugDescription)"
    case .key(let key): return "key     \(key)"
    case .wait(let ms): return "wait    \(ms)ms"
    case .expectDraft(let text, let timeoutMs, _): return "expect  the input box shows \(text.debugDescription) before Enter (up to \(timeoutMs)ms)"
    case .expect(let needle, let alternates, let bottom, let timeoutMs, _, _, _):
        let shown = ([needle] + alternates).map(\.debugDescription).joined(separator: " or ")
        return "expect  \(shown) on screen\(bottom.map { " (bottom \($0) lines)" } ?? "") (up to \(timeoutMs)ms)"
    case .expectPicker(let header, let footer, let timeoutMs, _, _):
        return "expect  a picker at the bottom\(header.map { " \($0.debugDescription)" } ?? "")\(footer.map { ", hint \($0.debugDescription)" } ?? "") (up to \(timeoutMs)ms)"
    case .arm: return "mark    the defaults file's modification time"
    case .expectResult(let prefix, _, _, let timeoutMs, _): return "expect  result line \(prefix.debugDescription)… (up to \(timeoutMs)ms)"
    case .selectRow(let label, let via, let timeoutMs, _, _):
        return "row     cursor to \(label.debugDescription)\(via.map { " (if absent, under \($0.debugDescription))" } ?? "") (up to \(timeoutMs)ms)"
    case .setEffort(let level, let timeoutMs, _, _): return "effort  picker's effort line to \(level.debugDescription) (up to \(timeoutMs)ms)"
    case .stepRow(let up, let timeoutMs, _): return "row     cursor one row \(up ? "above" : "below") the current value (up to \(timeoutMs)ms)"
    case .expectCurrentRow: return "expect  the cursor is on the current model's row (✔)"
    case .stepEffort(let up, let timeoutMs, _): return "effort  one level \(up ? "up (→)" : "down (←)") (up to \(timeoutMs)ms)"
    case .expectInput(let agent, _, _, let timeoutMs, _, _): return "expect  the picker closed and the \(agent.rawValue) input box is visible (up to \(timeoutMs)ms)"
    case .closePicker: return "close   Esc, only while the picker is showing"
    case .capture(let prefixes, _): return "capture result text (\(prefixes.joined(separator: " / "))…)"
    }
}

let args = Array(CommandLine.arguments.dropFirst())
#if os(Windows)
if args.first == "__console-bridge" {
    guard args.count == 2, let pid = UInt32(args[1]), pid > 0 else { exit(1) }
    exit(WindowsConsoleCommand.run(pid: pid))
}
#endif
if let problem = CommandLineCheck.problem(in: args) { fail(problem) }
let store = ConfigStore()

do {
    switch args.first {
    case "apply":
        guard args.count >= 2, let slot = Int(args[1]) else { fail("a preset number is needed.\n\n\(usage)") }
        var switcher = Switcher(config: try store.load())
        let trace = args.contains("--trace") ? Trace() : nil
        switcher.trace = trace
        switcher.onAwaitingUser = { model in
            FileHandle.standardError.write(Data("claude is asking whether to switch to \(model) — choose Enter (switch) or 2 (cancel) in that terminal…\n".utf8))
        }
        let target = try explicitTarget(args) ?? Detector.frontmost(willAskAutomation: noteAutomationPrompt)
        trace?.mark("find target")
        defer { if let trace { print("timing: " + trace.report) } }
        let result = try switcher.apply(slot: slot, to: target)
        print("\(result.target.host.appName) · \(result.target.agent.rawValue) · \(result.target.label)")
        print("→ \(result.summary)")
        if !result.confirmed { print("(the agent's confirmation text was not seen)") }
        if let detail = result.detail { print(detail) }
        else if trace != nil { result.confirmations.forEach { print("confirmation: \($0)") } }
        for warning in [result.warning, result.effortNote].compactMap({ $0 }) { print("⚠️ \(warning)") }
    case "effort":
        guard args.count >= 2, ["up", "down"].contains(args[1]) else { fail("slashcommand effort <up|down> [target]") }
        var switcher = Switcher(config: try store.load())
        let trace = args.contains("--trace") ? Trace() : nil
        switcher.trace = trace
        let target = try explicitTarget(args) ?? Detector.frontmost(willAskAutomation: noteAutomationPrompt)
        trace?.mark("find target")
        defer { if let trace { print("timing: " + trace.report) } }
        switcher.onAwaitingUser = { value in
            FileHandle.standardError.write(Data("claude is asking whether to switch to \(value) — choose Enter (switch) or 2 (cancel) in that terminal…\n".utf8))
        }
        let result = try switcher.stepEffort(up: args[1] == "up", on: target)
        print("\(result.target.host.appName) · \(result.target.agent.rawValue) · \(result.target.label)")
        print("→ \(result.summary)")
        if let detail = result.detail { print(detail) }
        for warning in [result.warning, result.effortNote].compactMap({ $0 }) { print("⚠️ \(warning)") }
    case "run":
        guard args.count >= 3, let slot = Int(args[1]), let agent = Agent(rawValue: args[2]) else {
            fail("slashcommand run <number> <claude|codex|grok|antigravity|opencode> [args…]")
        }
        #if os(macOS)
        let config = try store.load()
        let planned = try Switcher(config: config, codexModels: { CodexModels(models: []) }).preset(slot: slot, agent: agent)
        // `--dry-run` is ours only when it comes right after; every argument after it goes to the agent.
        let dryRun = args.count > 3 && args[3] == "--dry-run"
        if agent == .opencode {
            // opencode 2 has no `--model` among its launch options (measured on 2.0.25). Passing an unknown option makes opencode exit with an error.
            // So it just launches, and a separately started worker (`follow`) waits for the input box to appear in "this terminal", then runs the same switch as the hotkey.
            let help = Proc.run("/usr/bin/env", ["opencode", "--help"], timeout: 20)
            if help.ok, !Launch.openCodeTakesModel(help: help.out + help.err) {
                let extra = Array(args.dropFirst(dryRun ? 4 : 3))
                // This terminal is identified only by environment variables (not guessed from focus or folder; it could be another terminal in the same folder. PR #29 review).
                guard let host = Launch.currentTerminal(environment: ProcessInfo.processInfo.environment), let launched = Follow.Launched.current() else {
                    fail("this OpenCode version has no option to choose the model when it opens (`opencode --help` lists no --model), and this terminal cannot be addressed to switch after it opens (Orca · iTerm2 · WezTerm · kitty with remote control · tmux can; Ghostty gives a session no way to know its own terminal). Open the session, then switch with the shortcut.")
                }
                // The worker follows only while "this process" (which becomes opencode) is alive.
                let follow = try ["follow", String(slot), "--launched", launched.argument] + Launch.targetArguments(host: host, agent: agent)
                let command = [agent.executable] + extra
                if dryRun {
                    print(command.joined(separator: " "))
                    print("then, in this terminal: slashcommand \(follow.joined(separator: " "))")
                    exit(0)
                }
                try spawnDetached(follow)
                var argv: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) }
                argv.append(nil)
                execvp(command[0], argv)
                fail("could not run \(command[0]): \(String(cString: strerror(errno)))")
            }
        }
        // An agent that takes an id rather than an on-screen name looks the id up in that CLI's model list.
        var resolved: Launch.Resolved?
        if let listing = Launch.listing(agent: agent) {
            let result = Proc.run("/usr/bin/env", listing, timeout: 40)
            guard result.ok else {
                let detail = result.timedOut ? "timed out" : (result.err + result.out).trimmingCharacters(in: .whitespacesAndNewlines)
                fail("could not list the \(agent.displayName) models (\(listing.joined(separator: " "))): \(detail)")
            }
            // opencode shows the provider on screen by "name". That name is in opencode's model cache and, for a provider added by hand,
            // in the "applied config" (`opencode debug config`). If neither can be read, match by id only. Values in the config are never printed (names only).
            var providerNames: [String: String] = [:]
            if agent == .opencode {
                let config = Proc.run("/usr/bin/env", ["opencode", "debug", "config"], timeout: 20)
                providerNames = Launch.openCodeProviderNames(cache: try? Data(contentsOf: Launch.openCodeModelsCache),
                                                             config: config.ok ? Data(config.out.utf8) : nil)
            }
            resolved = try Launch.resolve(agent: agent, preset: planned, listing: result.out, providerNames: providerNames)
            if let note = resolved?.note { FileHandle.standardError.write(Data("slashcommand: \(note)\n".utf8)) }
        }
        let command = Launch.command(agent: agent, preset: planned, model: resolved?.model, extra: Array(args.dropFirst(dryRun ? 4 : 3)))
        if dryRun {
            print(command.joined(separator: " "))
        } else {
            // Turn this process into the agent, the same as typing it directly in the terminal.
            var argv: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) }
            argv.append(nil)
            execvp(command[0], argv)
            fail("could not run \(command[0]): \(String(cString: strerror(errno)))")
        }
        #else
        throw SlashCommandError(loc("This is not supported on this operating system yet."), reason: .unsupportedApp)
        #endif
    case "follow":
        // Internal: called by `run`. Waits for the input box of the just-opened session to appear in that terminal, then applies the preset.
        guard args.count >= 2, let slot = Int(args[1]) else { fail("slashcommand follow <number> <target>") }
        if args.contains("--detach") {
            try spawnDetached(args.filter { $0 != "--detach" }, wait: false)
        } else {
            guard let target = try explicitTarget(args), let launched = value(after: "--launched", in: args).flatMap(Follow.Launched.init(argument:)) else {
                fail("slashcommand follow needs a target and --launched <pid:start>")
            }
            let outcome = Follow.run(slot: slot, target: target, launched: launched, config: try store.load())
            Follow.log("run \(slot) \(target.agent.rawValue)@\(target.host.appName): \(outcome)")
        }
    case "where":
        let target = try explicitTarget(args) ?? Detector.frontmost(willAskAutomation: noteAutomationPrompt)
        if case .orcaChat = target.host {
            print("\(target.host.appName) · \(target.agent.rawValue) · " + loc("chat — switched through Orca's runtime, no keys"))
        } else if case .t3CodeChat = target.host {
            print("\(target.host.appName) · \(target.agent.rawValue) · " + loc("chat — switched through Accessibility, no keys"))
        } else {
            print("\(target.host.appName) · \(target.agent.rawValue) · \(target.label)")
        }
        #if os(macOS)
        if case .orca = target.host, (try? Detector.orcaActive(loadTerminals: Detector.orcaTerminals)) != nil { print("visible via   Accessibility") }
        #endif
    case "doctor":
        let target = try explicitTarget(args) ?? Detector.frontmost(willAskAutomation: noteAutomationPrompt)
        if case .orcaChat = target.host {
            print("target        \(target.host.appName) · \(target.agent.rawValue) · " + loc("chat — switched through Orca's runtime, no keys"))
            break
        }
        if case .t3CodeChat = target.host {
            print("target        \(target.host.appName) · \(target.agent.rawValue) · " + loc("chat — switched through Accessibility, no keys"))
            #if os(macOS)
            print("accessibility \(GhosttyScreen.trusted() ? "allowed" : "not allowed")")
            #endif
            break
        }
        print("target        \(target.host.appName) · \(target.agent.rawValue) · \(target.label)")
        #if os(macOS)
        if case .ghostty = target.host { print("accessibility \(GhosttyScreen.trusted() ? "allowed" : "not allowed")") }
        if case .orca = target.host { print("accessibility \(GhosttyScreen.trusted() ? "allowed" : "not allowed")") }
        if case .iterm = target.host {
            print("accessibility \(GhosttyScreen.trusted() ? "allowed" : "not allowed")")
            ITermBroadcast.report().forEach { print($0) }
        }
        #endif
        AgentVersions.report(for: target.agent).lines.forEach { print($0) }
        let io = try Switcher.terminalIO(for: target)
        if let screen = io.screen() {
            #if os(Windows)
            if case .orca = target.host { print("runtime       \(OrcaRuntime.windowsTransportStatus())") }
            #endif
            print("screen read   ok (\(screen.count) lines)")
            let ready = Readiness.inputVisible(agent: target.agent, screen: screen)
            print("input box     \(ready ? "visible — can switch" : "not visible — will not switch")")
            // When making a test sample: save the screen exactly as the product reads it to a file (the tail of `orca terminal read` can drop the bottom lines).
            if let path = value(after: "--dump", in: args), let snapshot = io.snapshot() {
                let object: [String: Any] = ["draft": snapshot.draft as Any, "tail": snapshot.lines]
                do {
                    let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted])
                    let url = URL(fileURLWithPath: path)
                    #if os(Windows)
                    try data.write(to: url, options: .atomic)
                    #else
                    // Created 0600 before any byte is in it, then renamed over the target, so the file is never readable by others.
                    let temporary = url.path + ".tmp-\(getpid())"
                    guard FileManager.default.createFile(atPath: temporary, contents: data, attributes: [.posixPermissions: 0o600]),
                          rename(temporary, url.path) == 0 else {
                        try? FileManager.default.removeItem(atPath: temporary)
                        throw CocoaError(.fileWriteUnknown)
                    }
                    #endif
                    print("screen saved: \(path) (it contains the screen and your draft; do not share it unedited)")
                } catch {
                    fail("could not save screen dump: \(error.localizedDescription)")
                }
            }
            if args.contains("--screen") {
                let count = value(after: "--lines", in: args).flatMap(Int.init) ?? 8
                screen.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(count).forEach { print("  | " + $0.prefix(140)) }
            }
            if !ready {
                print("reason        \(SlashCommandError.Reason.agentNotReady.rawValue)")
                exit(SlashCommandError.Disposition.nothingSent.exitCode)
            }
        } else {
            print("screen read   failed — will not switch")
            print("reason        \(SlashCommandError.Reason.screenUnreadable.rawValue)")
            exit(SlashCommandError.Disposition.nothingSent.exitCode)
        }
    case "probe-orca":
        #if os(macOS)
        OrcaProbe.run(seconds: value(after: "--seconds", in: args).flatMap(Double.init) ?? 30)
        #else
        throw SlashCommandError(loc("This is not supported on this operating system yet."), reason: .unsupportedApp)
        #endif
    case "list":
        let config = try store.load()
        for (index, slot) in config.slots.enumerated() {
            let custom: String
            if slot.shortcut != nil {
                let effective = config.effectiveShortcut(forSlot: index)
                #if os(Windows)
                custom = "  [\(WindowsAppModel.shortcutLabel(effective))]"
                #else
                custom = "  [\(effective.macDisplay)]"
                #endif
            } else {
                custom = ""
            }
            print("\(index + 1)  \(slot.listing)\(custom)")
        }
        if config.effortKeys {
            if config.effortUpShortcut != nil {
                #if os(Windows)
                print("effort up    [\(WindowsAppModel.shortcutLabel(config.effectiveEffortUpShortcut))]")
                #else
                print("effort up    [\(config.effectiveEffortUpShortcut.macDisplay)]")
                #endif
            }
            if config.effortDownShortcut != nil {
                #if os(Windows)
                print("effort down  [\(WindowsAppModel.shortcutLabel(config.effectiveEffortDownShortcut))]")
                #else
                print("effort down  [\(config.effectiveEffortDownShortcut.macDisplay)]")
                #endif
            }
        }
        #if os(Windows)
        if let warning = WindowsAppModel.modifierWarning(for: config) { print("⚠️ \(warning)") }
        if let warning = WindowsAppModel.reservedKeyWarning(for: config) { print("⚠️ \(warning)") }
        if let warning = config.shortcutWarning { print("⚠️ \(warning)") }
        if let warning = WindowsAppModel.duplicateShortcutWarning(for: config) { print("⚠️ \(warning)") }
        #else
        if let warning = config.modifierWarning { print("⚠️ \(warning)") }
        if let warning = config.shortcutWarning { print("⚠️ \(warning)") }
        if let warning = config.duplicateShortcutWarning { print("⚠️ \(warning)") }
        #endif
        if let warning = config.unknownKeyWarning { print("⚠️ \(warning)") }
    case "plan":
        guard args.count >= 3, let slot = Int(args[1]), let agent = Agent(rawValue: args[2]) else {
            fail("slashcommand plan <number> <claude|codex>")
        }
        let planned = try Switcher(config: try store.load()).plan(slot: slot, agent: agent)
        print("\(agent.rawValue) \(planned.preset.model) · \(planned.preset.effort)")
        planned.steps.forEach { print("  " + describe($0)) }
        if let fallback = planned.fallback {
            print("if the picker has no row for that model (the default is changed and put back):")
            fallback.forEach { print("  " + describe($0)) }
        }
    case "path":
        print(store.url.path)
    default:
        #if os(Windows)
        let windowsUsage = """
        slashcommand — switch the model and effort of the agent in the frontmost terminal to a preset

          slashcommand apply <number> [target] [--trace]   apply a preset (--trace: time per step)
          slashcommand effort <up|down> [target] [--trace]   keep the model, move the effort one level
          slashcommand where                   the frontmost terminal and its agent
          slashcommand doctor [target] [--screen [--lines N]] [--dump file.json]  check the target, screen reading and input box (sends nothing)
          slashcommand list                    the presets
          slashcommand plan <number> <claude|codex>   print the keys that would be sent (runs nothing)
          slashcommand path                    where the presets file is

        target (default: the frontmost terminal of the frontmost app):
          --app windowsterminal|orca|wezterm   as if that app were the frontmost one
          --console <pid> --agent <agent>      target a Windows console process directly
          --orca <handle> [--agent <agent>]
          --wezterm <pane id> [--wezterm-socket <path>] --agent <agent>
        agents: claude · codex · grok · antigravity · opencode

        Output of this tool is in English; the sentences an agent switch reports follow the system language.
        """
        print(windowsUsage)
        #else
        print(usage)
        #endif
        exit(args.isEmpty || args.first == "help" || args.first == "--help" || args.first == "-h" ? 0 : 1)
    }
} catch let error as SlashCommandError {
    var out = "\(error.disposition.rawValue) \(error.reason.rawValue)\nslashcommand: \(error)\n"
    // A refused Orca read also says, in counts only, what the reader saw (the same line the app writes to its log).
    if let diagnostic = error.diagnostic {
        out += "orca read: \(diagnostic)\n"
    }
    FileHandle.standardError.write(Data(out.utf8))
    exit(error.disposition.exitCode)
} catch {
    fail("\(error)")
}
