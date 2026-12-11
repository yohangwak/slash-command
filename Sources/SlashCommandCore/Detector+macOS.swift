#if os(macOS)
import AppKit
import Foundation

extension Detector {
    /// The frontmost terminal of the frontmost app and the agent in it. For a terminal driven by AppleScript, it first checks automation permission
    /// (if a permission dialog appears it calls `willAskAutomation` and waits for the answer — `AutomationConsent.ensure`).
    /// If it showed a dialog to get permission, it continues only when that app is back in front.
    public static func frontmost(willAskAutomation: @escaping () -> Void = {}) throws -> Target {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bundleID = app.bundleIdentifier else {
            throw SlashCommandError(loc("Cannot tell which app is in front."), reason: .unsupportedApp)
        }
        let appName = app.localizedName ?? bundleID
        // If the user moved to another app while answering the permission dialog, do not change the terminal behind it.
        var frontPID = app.processIdentifier
        if try AutomationConsent.ensure(bundleID: bundleID, appName: appName, willAsk: willAskAutomation) {
            try AutomationConsent.requireFront(bundleID: bundleID, appName: appName)
            // While answering the dialog, another process of the same app may have come to the front.
            if let now = NSWorkspace.shared.frontmostApplication, now.bundleIdentifier == bundleID { frontPID = now.processIdentifier }
        }
        return try target(bundleID: bundleID, appName: appName, frontPID: frontPID)
    }

    /// `frontPID` is the pid of the frontmost app (as reported by `NSWorkspace.frontmostApplication`). It is used to pick the «frontmost» process when more than one instance of the same app is running.
    /// If unknown (`--bundle`, which asks as if that app were in front), it looks for the active one among the running ones.
    public static func target(bundleID: String, appName: String, frontPID: Int32? = nil) throws -> Target {
        switch bundleID {
        case ghosttyBundleID: return try ghostty()
        case orcaBundleID: return try orca(pid: frontProcess(known: frontPID, bundleID: orcaBundleID))
        case t3CodeBundleID: return try t3Code(pid: frontProcess(known: frontPID, bundleID: t3CodeBundleID))
        case itermBundleID: return try iterm()
        case weztermBundleID: return try wezterm(frontPID: frontProcess(known: frontPID, bundleID: weztermBundleID))
        case kittyBundleID: return try kitty(frontPID: frontProcess(known: frontPID, bundleID: kittyBundleID))
        default:
            throw SlashCommandError(loc("%@ is not supported. Press it in Ghostty, Orca, T3 Code, iTerm2, WezTerm or kitty.", appName), reason: .unsupportedApp)
        }
    }

    /// The frontmost process. If the caller knows a pid, use it — picking the «active» one from the running-app list
    /// can be wrong in a long-lived app (measured 2026-10-13: with two WezTerms running and the later-launched one in front, 2 of 4 shortcut presses
    /// went to the shell of the first-launched one. A list read by a freshly launched process at the same moment was right).
    static func frontProcess(known: Int32?, bundleID: String, active: (String) -> Int32? = Detector.activeProcess) -> Int32? {
        known ?? active(bundleID)
    }

    static func activeProcess(bundleID: String) -> Int32? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first(where: \.isActive)?.processIdentifier
    }

    // MARK: Ghostty

    public static func ghostty() throws -> Target {
        let script = """
        tell application "Ghostty"
            if (count of windows) is 0 then return ""
            set t to focused terminal of selected tab of front window
            set ttyPath to ""
            try
                set ttyPath to tty of t
            end try
            return (id of t) & linefeed & (name of t) & linefeed & (working directory of t) & linefeed & ttyPath
        end tell
        """
        let result = GhosttyIO.osascript(script)
        guard result.ok else {
            let detail = result.err.trimmingCharacters(in: .whitespacesAndNewlines)
            throw SlashCommandError(loc("Could not read the frontmost Ghostty terminal: %@", detail), reason: .ioFailed).quotingOutput([detail])
        }
        let parts = result.out.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, !parts[0].isEmpty else {
            throw SlashCommandError(loc("Ghostty has no open window."), reason: .noAgent)
        }
        let id = parts[0]
        let name = parts[1]
        let cwd = parts.count > 2 ? parts[2] : ""
        let tty = parts.count > 3 ? parts[3].trimmingCharacters(in: .whitespaces) : ""

        // Ghostty 1.4 tells each terminal's tty (measured 2026-12-03, Ghostty 1.4.0; 1.3.1 did not). Then the agent is the one
        // running on that tty, as in WezTerm and kitty, and a tmux client in front is followed into its pane.
        if !tty.isEmpty, let device = TTYProcesses.device(ofTTY: tty) {
            return try session(host: .ghostty(terminalID: id), appName: "Ghostty", label: name, table: ProcessTable.snapshot(), device: device)
        }
        // Ghostty 1.3 does not tell the tty. The title ("claude" in a folder name counts too) and the agents running in the same folder
        // (possibly in another window) only name candidates; the terminal's own screen has to show that agent's input box.
        let candidates: Set<Agent> = agent(inTitle: name).map { [$0] } ?? AgentProcesses.kinds(inDirectory: cwd)
        guard !candidates.isEmpty else {
            throw SlashCommandError(loc("The frontmost Ghostty terminal (%@) is not a supported agent session (%@).", name, Agents.displayList), reason: .noAgent).quoting([name])
        }
        guard let lines = GhosttyIO(terminalID: id).screen() else {
            throw SlashCommandError(Switcher.unreadable(.ghostty(terminalID: id)), reason: .screenUnreadable)
        }
        return try ghosttyWithoutTTY(id: id, name: name, candidates: candidates, screen: lines)
    }

    /// Ghostty 1.3: the candidate whose input box this terminal shows. Nothing proves the agent runs on this computer (it may be over ssh),
    /// so the defaults file here is not taken as its own.
    static func ghosttyWithoutTTY(id: String, name: String, candidates: Set<Agent>, screen lines: [String]) throws -> Target {
        guard let agent = agent(onScreen: lines), candidates.contains(agent) else {
            if candidates.count == 1, let only = candidates.first {
                throw SlashCommandError(loc("Not switched: the %@ input box is not visible. If a permission prompt or a picker is showing, deal with that first.", only.displayName), reason: .agentNotReady)
            }
            throw SlashCommandError(loc("The frontmost Ghostty terminal (%@) cannot be told apart: Claude Code and Codex are both running in the same folder.", name), reason: .targetAmbiguous).quoting([name])
        }
        var target = Target(host: .ghostty(terminalID: id), agent: agent, label: name)
        target.defaultsAreLocal = false
        target.proof = .screenOnly
        return target
    }

    /// The agent running in that terminal when only the handle is known.
    public static func orcaAgent(handle: String) -> Agent? {
        AgentProcesses.agentProcess(orcaHandle: handle)?.agent
    }

    /// `pid`: the Orca process in front when the hotkey was pressed. With more than one Orca running, its tab strip is the one
    /// read; nil reads the first running Orca (`--bundle`, or no front process known).
    public static func orca(pid: pid_t? = nil) throws -> Target {
        try orca(pid: pid, runtimePID: OrcaRuntime.runtimePID, active: { try orcaActive(pid: $0, loadTerminals: orcaTerminals) })
    }

    static func orca(pid: pid_t?, runtimePID: () -> Int32?, active: (pid_t?) throws -> OrcaActive) throws -> Target {
        // Orca's terminal and session lists, and the writes, go through the runtime named in `orca-runtime.json`. When that runtime
        // is another Orca process than the one in front, its lists would be matched against this one's tab strip and the keys
        // would go to its terminals, so nothing is sent (the same rule as the app's check after an Orca start, Pullfrog #64).
        if let pid, let runtime = runtimePID(), runtime != pid {
            throw SlashCommandError(loc("Not sent: another Orca is running and Slash Command reads that one's tabs, not this one's. Quit one of them and press again."), reason: .targetAmbiguous)
        }
        // The terminal list is read after the tab strip (which can take up to 1.2 s, `OrcaView.readStrip`), and the same list both
        // matches the strip and picks the pane, so a pane chosen while the strip was being read is not missed (Pullfrog #62).
        switch try active(pid) {
        case .chat(let target):
            return target
        case .terminal(let active, let payload):
            // If tmux is running as the «foreground job» in that terminal, go into the tmux pane that client is looking at (write and read via tmux too).
            // Used as-is through Orca, the bottom of the screen is tmux's status line, and if panes are split the text of several panes is mixed on one screen.
            if let handle = try? OrcaState.pane(in: payload, active: active).handle, let inside = try orcaTmux(handle: handle) {
                return inside
            }
            return try OrcaState.target(in: payload, active: active, processAgent: AgentProcesses.agentProcess(orcaHandle:))
        }
    }

    /// If a tmux client is the foreground job in that Orca terminal, the tmux pane that client is looking at. Otherwise nil.
    public static func orcaTmux(handle: String) throws -> Target? {
        let table = ProcessTable.snapshot()
        let client = AgentProcesses.tmuxClient(orcaHandle: handle, entries: table.entries, parents: table.parents,
                                               isTmux: { TTYProcesses.isTmux(executable: ProcessTable.executablePath(of: $0)) })
        return try client.map { try TmuxFront.target(client: $0, table: table, outer: "Orca") }
    }

    public enum OrcaActive {
        case terminal(OrcaState.Active, payload: [String: Any])
        case chat(Target)
    }

    /// Identifies the workspace and tab shown on screen using Orca's tab strip read through accessibility. `loadTerminals` reads
    /// Orca's terminal list; it is called after the strip is read, and the list it returns is the one the answer comes with.
    /// `pid`: the Orca process to read (the app's check after an Orca start); nil reads the first running Orca.
    public static func orcaActive(pid: pid_t? = nil, loadTerminals: () throws -> [String: Any]) throws -> OrcaActive {
        let (reading, stats) = OrcaView.readStrip(pid: pid)
        // Each refusal carries a count-only line for the log (`OrcaView.StripStats`): which conclusion the reader reached, and what it saw.
        func refused(_ message: String, _ outcome: String, reason: SlashCommandError.Reason = .targetAmbiguous) -> SlashCommandError {
            SlashCommandError(message, reason: reason).diagnosing(OrcaView.StripStats.diagnostic(orcaVersion: OrcaView.runningVersion(pid: pid), outcome: outcome, stats: stats),
                                                                  outcome: outcome)
        }
        var outcome = "unreadable"
        if case .read(let strip) = reading {
            // Titles alone cannot prove which workspace is visible; the sidebar's current row does. Without it, nothing is sent.
            guard strip.currentWorkspaces.count == 1, let visible = strip.currentWorkspaces.first else {
                throw refused(loc("Not sent: could not see which Orca workspace is open. If Orca just opened this window, wait a moment and press again; otherwise show Orca's sidebar with that workspace in view."), "noCurrentWorkspace", reason: .targetAmbiguous)
            }
            // A workspace in a paired Orca environment runs on another computer: this Orca's runtime does not list, read or write its
            // terminals, so nothing here could prove which one is on screen (2026-11-24, home Mac 2: "tabs do not line up" three times).
            if strip.currentHosts.count == 1, OrcaView.isPairedEnvironment(host: strip.currentHosts[0]) {
                throw refused(Detector.pairedEnvironmentRefusal, "pairedEnvironment", reason: .remoteHost)
            }
            let payload = try loadTerminals()
            let layouts = payload["visualLayouts"] as? [[String: Any]] ?? []
            var resolution = OrcaView.resolve(strip: strip, layouts: layouts)
            // A strip that is not just the workspace's terminals in one row — browser, file or chat tabs open, or tabs split into groups
            // side by side, which marks one active tab per group: Orca's session list says what each tab is, how the groups are
            // laid out and which has focus. Without it (an older Orca, or an answer of another shape) the strip stays refused.
            var sessionList = "no session list"
            if resolution == .noMatch || resolution == .noActiveTab,
               case .success(let answer) = OrcaRuntime.call("session.tabs.list", ["worktree": visible]),
               let session = OrcaView.sessionTabs(session: answer, visibleWorktree: visible) {
                sessionList = "with session list"
                resolution = OrcaView.resolve(strip: strip, layouts: layouts, session: session)
            }
            switch resolution {
            case .notATerminal:
                throw refused(loc("The frontmost Orca tab is not a terminal."), "notATerminal", reason: .noAgent)
            case .tab(let active):
                return .terminal(active, payload: payload)
            case .chat(_, let sessionID, let name):
                guard let agent = orcaChatAgent(named: name) else {
                    throw refused(loc("Not switched: Slash Command does not support this agent's chats in Orca. Use a terminal tab for this agent."), "unsupportedChat", reason: .noAgent)
                }
                return .chat(Target(host: .orcaChat(sessionID: sessionID), agent: agent, label: "chat"))
            case .terminalTitleNotUnique:
                throw refused(loc("Not sent: another Orca tab has the same title as this terminal, so it cannot be told apart. Rename one of them."), "terminalTitleNotUnique", reason: .targetAmbiguous)
            case .chatTitleNotUnique:
                throw refused(loc("Not sent: another Orca tab has the same title as this chat, so it cannot be told apart. Rename one of them, or send a message first so Orca names the chat."), "chatTitleNotUnique", reason: .targetAmbiguous)
            case .ambiguous:
                throw refused(loc("Orca has two or more workspaces with the same tab titles in the same order, so the visible terminal cannot be told apart. Give the tabs different names."), "ambiguous", reason: .targetAmbiguous)
            case .noMatch:
                throw refused(loc("Not sent: the Orca tabs on screen do not line up with Orca's list of this workspace's tabs, so the visible terminal cannot be told apart."), "noMatch, \(sessionList)", reason: .targetAmbiguous)
            case .noActiveTab:
                outcome = "noActiveTab, \(sessionList)"
            }
        } else if case .pageNotReady = reading {
            throw refused(loc("Not sent: Orca is still making its tabs readable to Slash Command, which takes up to a minute after Orca starts. Press again shortly."), "pageNotReady", reason: .screenUnreadable)
        } else if !GhosttyScreen.trusted() {
            var error = SlashCommandError(loc("Not sent: Slash Command needs the %@ permission to see which Orca tab is on screen. Turn it on in System Settings → Privacy & Security, then press again.", SettingsNames.accessibility), reason: .needsAccessibility)
            error.needsAccessibility = true
            throw error
        }
        throw refused(loc("Not sent: could not tell which Orca tab is on screen. If Orca just opened or rearranged this window, wait a moment and press again; if it keeps happening, an Orca update may have changed its tab strip."), outcome, reason: .targetAmbiguous)
    }

    /// Maps an Orca structured chat tab's `agent` string to a Slash Command agent.
    static func orcaChatAgent(named name: String) -> Agent? {
        if name == "opencode2" { return .opencode }
        return Agent(rawValue: name)
    }

    // MARK: T3 Code

    /// Passively inspects T3 Code's frontmost window without clicking or opening the model picker.
    /// The returned `Target.agent` is a passive best-effort guess for `where`, `doctor`, and the menu bar;
    /// active switching in `T3CodeChatDriver` always resolves the authoritative provider tab inside the picker.
    public static func t3Code(pid: pid_t? = nil) throws -> Target {
        switch T3CodeView.inspect(pid: pid) {
        case .ready(let resolvedPID, let route, _, let inferredAgent):
            return Target(host: .t3CodeChat(pid: resolvedPID, route: route), agent: inferredAgent, label: "chat")
        case .notTrusted:
            var error = SlashCommandError(loc("Not sent: Slash Command needs the %@ permission to see and switch T3 Code chats. Turn it on in System Settings → Privacy & Security, then press again.", SettingsNames.accessibility), reason: .needsAccessibility)
            error.needsAccessibility = true
            throw error
        case .notRunning:
            throw SlashCommandError(loc("T3 Code is not running."), reason: .noAgent)
        case .pageNotReady:
            throw SlashCommandError(loc("Not sent: T3 Code is still making its window readable to Slash Command. Wait a moment and press again."), reason: .screenUnreadable)
        case .unreadable:
            throw SlashCommandError(loc("Not switched: could not read the T3 Code window."), reason: .screenUnreadable)
        case .notAChat:
            throw SlashCommandError(loc("The frontmost T3 Code view is not a chat."), reason: .noAgent)
        case .focusedInTerminal:
            throw SlashCommandError(loc("Not switched: T3 Code's built-in terminal is not supported. Click the chat composer to switch the chat model, or use Ghostty, Orca, iTerm2, WezTerm or kitty for terminal agents."), reason: .noAgent)
        case .ambiguousTriggers:
            throw SlashCommandError(loc("Not switched: T3 Code shows more than one model picker, so the active chat cannot be told apart."), reason: .targetAmbiguous)
        case .unsupportedPicker:
            throw SlashCommandError(loc("Not switched: T3 Code's model picker is not on a single-model chat."), reason: .noAgent)
        }
    }

}

extension AgentProcesses {
    static func kinds(inDirectory directory: String) -> Set<Agent> {
        guard !directory.isEmpty else { return [] }
        let wanted = URL(fileURLWithPath: directory).standardizedFileURL.path
        let ps = Proc.run("/bin/ps", ["-axo", "pid=,tty=,args="], timeout: 5)
        guard ps.ok else { return [] }
        var candidates: [(pid: String, agent: Agent)] = []
        for line in ps.out.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard fields.count == 3, fields[1] != "??",
                  let agent = agent(forCommandLine: String(fields[2])) else { continue }
            candidates.append((String(fields[0]), agent))
        }
        guard !candidates.isEmpty else { return [] }
        let lsof = Proc.run("/usr/sbin/lsof",
                            ["-a", "-d", "cwd", "-Fpn", "-p", candidates.map(\.pid).joined(separator: ",")],
                            timeout: 5)
        var cwdByPID: [String: String] = [:]
        var current: String?
        for line in lsof.out.split(separator: "\n") {
            if line.hasPrefix("p") {
                current = String(line.dropFirst())
            } else if line.hasPrefix("n"), let pid = current {
                cwdByPID[pid] = URL(fileURLWithPath: String(line.dropFirst())).standardizedFileURL.path
            }
        }
        return Set(candidates.filter { cwdByPID[$0.pid] == wanted }.map(\.agent))
    }

    /// Orca gives each terminal `ORCA_TERMINAL_HANDLE` as an environment variable. Among the processes that have that value, find the agent.
    /// If an agent started another agent as a child (e.g. claude runs `codex exec`), pick the outer one.
    /// The environment may contain secrets, so this output is not kept anywhere.
    static func agentProcess(orcaHandle handle: String) -> AgentProcess? {
        let table = ProcessTable.snapshot()
        if !table.entries.isEmpty {
            return agentProcess(orcaHandle: handle, entries: table.entries, parents: table.parents,
                                isTmux: { TTYProcesses.isTmux(executable: ProcessTable.executablePath(of: $0)) })
        }
        // If it cannot be read inside the process, read the same information with `ps`.
        let ps = Proc.run("/bin/ps", ["-axEww", "-o", "pid=,ppid=,pgid=,tpgid=,tty=,command="], timeout: 5)
        guard ps.ok else { return nil }
        return agentProcess(orcaHandle: handle, psOutput: ps.out, startTime: ProcessTable.startTime(of:))
    }


}
#endif
