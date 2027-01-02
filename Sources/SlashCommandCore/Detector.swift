import Foundation

public enum TerminalHost: Equatable, Sendable {
    case ghostty(terminalID: String)
    case orca(handle: String)
    case orcaChat(sessionID: String)
    /// T3 Code chat composer on macOS (driven via Accessibility, zero keys).
    /// `route` pins the detected thread route so switching chats mid-flight fails closed instead of modifying another thread.
    case t3CodeChat(pid: Int32, route: String)
    /// tmux pane (`%3`, `session:window.pane`). `socket` is the `tmux -L` name or the `-S` path (a path if it contains `/`).
    case tmux(socket: String?, pane: String)
    /// kitty window id and remote-control socket (`unix:/path`).
    case kitty(socket: String, window: String)
    /// WezTerm pane id. `socket` is the path of that GUI's mux socket (if none, the GUI `wezterm cli` picks).
    case wezterm(socket: String?, pane: String)
    /// The `unique id` of an iTerm2 session.
    case iterm(sessionID: String)
    #if os(Windows)
    case windowsConsole(pid: Int32, start: UInt64)
    #endif

    public var appName: String {
        switch self {
        case .ghostty: return "Ghostty"
        case .orca, .orcaChat: return "Orca"
        case .t3CodeChat: return "T3 Code"
        case .tmux: return "tmux"
        case .kitty: return "kitty"
        case .wezterm: return "WezTerm"
        case .iterm: return "iTerm2"
        #if os(Windows)
        case .windowsConsole: return "Windows Terminal"
        #endif
        }
    }
}

public struct Target: Equatable, Sendable {
    public let host: TerminalHost
    public let agent: Agent
    /// A human-readable description (terminal title, etc.).
    public let label: String
    #if os(Windows)
    var windowsFrontPID: Int32? = nil
    var windowsWindow: UInt? = nil
    var windowsPaneIdentity: String? = nil
    var windowsRequiresForeground = false
    #endif
    /// Whether the defaults file this app reads and restores is the agent's own, that is, the agent is known to run on this computer.
    public var defaultsAreLocal = true
    /// How the agent was found. `.process` is checked again before keys are sent (`Switcher.stillInFront`).
    public var proof: AgentProof = .screenOnly

    public init(host: TerminalHost, agent: Agent, label: String) {
        self.host = host
        self.agent = agent
        self.label = label
    }
}

/// What shows that the agent is the one in front in that terminal.
public enum AgentProof: Equatable, Sendable {
    /// The agent's process on this computer is the terminal's foreground job: its pid and start time (`ProcessTable.startTime`), so a reused pid is told apart.
    case process(pid: Int32, started: UInt64)
    /// The terminal runs on another computer (an Orca SSH workspace): only Orca's list names the agent.
    case listedRemote
    /// No process is known (Ghostty 1.3 gives no tty, Windows): only the screen shows the agent.
    case screenOnly
}

/// An agent process found in front in a terminal.
public struct AgentProcess: Equatable, Sendable {
    public let agent: Agent
    public let pid: Int32
    /// 0 when unknown; then the process cannot be checked again and the target carries no `.process` proof.
    public let started: UInt64

    public init(agent: Agent, pid: Int32, started: UInt64) {
        self.agent = agent
        self.pid = pid
        self.started = started
    }

    var proof: AgentProof { started == 0 ? .screenOnly : .process(pid: pid, started: started) }
}

public enum Detector {
    public static let itermBundleID = "com.googlecode.iterm2"
    public static let ghosttyBundleID = "com.mitchellh.ghostty"
    public static let orcaBundleID = "com.stablyai.orca"
    public static let t3CodeBundleID = "com.t3tools.t3code"
    public static let supportedBundleIDs: Set<String> = [ghosttyBundleID, orcaBundleID, t3CodeBundleID, itermBundleID, weztermBundleID, kittyBundleID]

    /// The agent whose input box is «visible» on screen. nil if it cannot be narrowed to one (both visible or neither visible).
    static func agent(onScreen lines: [String]) -> Agent? {
        let visible = Agent.allCases.filter { Readiness.inputVisible(agent: $0, screen: lines) }
        return visible.count == 1 ? visible.first : nil
    }

    static func agent(inTitle title: String) -> Agent? {
        let lower = title.lowercased()
        let hasClaude = lower.contains("claude")
        let hasCodex = lower.contains("codex")
        if hasClaude != hasCodex { return hasClaude ? .claude : .codex }
        return nil
    }

    #if os(Windows)
    public static var orcaExtraDirectories: [String] {
        get throws { [try WindowsPaths.requiredEnvironment("LOCALAPPDATA") + "/Programs/orca/resources/bin"] }
    }
    #else
    public static var orcaExtraDirectories: [String] { [] }
    #endif

    // MARK: Orca

    /// The refusal for a workspace in a paired Orca environment (`OrcaView.isPairedEnvironment(host:)`).
    public static var pairedEnvironmentRefusal: String {
        loc("Not sent: this Orca workspace runs on another computer that Orca is paired with. Slash Command switches agents only in workspaces that run on this computer.")
    }

    /// The terminal list and screen layout. Asks the Orca app directly, and if that fails asks through the `orca` command.
    public static func orcaTerminals() throws -> [String: Any] {
        #if os(Windows)
        switch OrcaRuntime.call("terminal.list", ["includeVisualLayouts": true]) {
        case .success(let payload): return payload
        case .failure(.failed(let message)): throw SlashCommandError(message, reason: .ioFailed).quotingOutput([message])
        case .failure(.unavailable): break
        }
        #else
        if case .success(let payload) = OrcaRuntime.call("terminal.list", ["includeVisualLayouts": true]) {
            return payload
        }
        #endif
        #if os(Windows)
        let orcaCommand = try Proc.locate("orca", extra: orcaExtraDirectories)
        #else
        let orcaCommand = Proc.locate("orca")
        #endif
        guard let orca = orcaCommand else {
            throw SlashCommandError(loc("Could not connect to the Orca app, and the orca command was not found either."), reason: .ioFailed)
        }
        let result = Proc.run(orca, ["terminal", "list", "--include-visual-layouts", "--json"],
                              env: OrcaIO.cleanEnv, cwd: OrcaIO.runtimeWorkingDirectory, timeout: 10)
        guard result.ok,
              let json = OrcaJSON.object(result.out),
              let payload = json["result"] as? [String: Any] else {
            let summary = OrcaIO.errorSummary(result)
            throw SlashCommandError(loc("Could not read the Orca terminal list: %@", summary), reason: .ioFailed).quotingOutput(result.timedOut ? [] : [summary])
        }
        return payload
    }
}

/// The workspace and tab currently shown on the Orca screen.
///
/// Originally only read from Orca's state DB because `terminal show` without a handle returns a terminal unrelated to the screen
/// (measured 2026-10-05). Since Orca 1.4.255 `workspaceSession` is split into parts (first measured on 1.4.256, 2026-11-11) and the
/// legacy row is refused; runtime `worktree.ps` reports `isActive` (see `OrcaAuthority` and `docs/orca-windows-authority.md`),
/// while this state-DB reader remains for Orca 1.4.254 and earlier and fails closed if the format changes.
public enum OrcaState {
    public struct Active: Equatable, Sendable {
        public let worktreeID: String
        public let tabID: String

        public init(worktreeID: String, tabID: String) {
            self.worktreeID = worktreeID
            self.tabID = tabID
        }
    }

    #if os(Windows)
    static var supportDirectory: URL {
        get throws { URL(fileURLWithPath: try WindowsPaths.requiredEnvironment("APPDATA")).appendingPathComponent("orca") }
    }

    static func databaseURL() throws -> URL {
        try databaseURL(in: supportDirectory)
    }
    #else
    static var supportDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/orca")
    }

    static func databaseURL() -> URL { databaseURL(in: supportDirectory) }
    #endif

    static func databaseURL(in supportDirectory: URL) -> URL {
        var profile = "local-default"
        let index = supportDirectory.appendingPathComponent("orca-profile-index.json")
        if let data = try? Data(contentsOf: index),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let active = json["activeProfileId"] as? String,
           isSafeProfileID(active) {
            profile = active
        }
        return supportDirectory.appendingPathComponent("profiles").appendingPathComponent(profile).appendingPathComponent("profile-state.db")
    }

    static func isSafeProfileID(_ id: String) -> Bool {
        !id.isEmpty && id != "." && id != ".."
            && !id.contains("/") && !id.contains("\\") && !id.contains("\0")
    }

    /// Percent-encodes `?`, `#`, and `%` so SQLite's `file:<path>?mode=ro` URI parser treats them as literal path bytes.
    static func sqliteReadOnlyURI(path: String) -> String {
        let escaped = path
            .replacingOccurrences(of: "%", with: "%25")
            .replacingOccurrences(of: "?", with: "%3F")
            .replacingOccurrences(of: "#", with: "%23")
        return "file:\(escaped)?mode=ro"
    }

    /// Refusal when Orca's state database does not authoritatively record the visible tab (Orca 1.4.255+ splits
    /// `workspaceSession` into `profile_state_document_parts_meta`, leaving the legacy row stale).
    public static var unreadableVisibleTabRefusal: String {
        loc("Not sent: this version of Orca does not save the visible tab where Slash Command can read it. Use Windows Terminal or WezTerm instead.")
    }

    private struct PartsTableAnswer: Decodable { let table: Int }
    private struct SessionPartsAnswer: Decodable { let parts: Int }

    private static let partsTableQuery = """
    select json_object('table', (select count(*) from sqlite_master where type = 'table' and name = 'profile_state_document_parts_meta'))
    """

    private static let workspaceSessionPartsQuery = """
    select json_object('parts', count(*)) from profile_state_document_parts_meta where domain = 'workspaceSession'
    """

    private static func partsTableCount(from answer: String?) -> Int? {
        guard let answer,
              let parsed = try? JSONDecoder().decode(PartsTableAnswer.self, from: Data(answer.utf8)),
              parsed.table == 0 || parsed.table == 1 else {
            return nil
        }
        return parsed.table
    }

    /// Whether `profile_state_documents` (`workspaceSession`) is still authoritative.
    /// Returns `true` when the split-parts metadata table is absent or has no `workspaceSession` row,
    /// `false` when `workspaceSession` is split into parts (Orca 1.4.255+), and `nil` when either answer is unreadable.
    static func legacyRowIsAuthoritative(tableAnswer: String?, partsAnswer: String? = nil) -> Bool? {
        guard let tableCount = partsTableCount(from: tableAnswer) else { return nil }
        if tableCount == 0 { return true }
        guard let partsAnswer,
              let parsed = try? JSONDecoder().decode(SessionPartsAnswer.self, from: Data(partsAnswer.utf8)),
              parsed.parts >= 0 else {
            return nil
        }
        return parsed.parts == 0
    }

    public static func active() throws -> Active {
        #if os(Windows)
        let database = try databaseURL()
        #else
        let database = databaseURL()
        #endif
        return try active { sql in
            #if os(Windows)
            return WindowsOrcaState.query(database: database.path, sql: sql)
            #else
            return Proc.run("/usr/bin/sqlite3", ["-readonly", sqliteReadOnlyURI(path: database.path), sql], timeout: 5)
            #endif
        }
    }

    static func active(runQuery: (String) -> ProcResult) throws -> Active {
        let tableResult = runQuery(partsTableQuery)
        let tableAnswer = tableResult.ok ? tableResult.out : nil
        let partsAnswer: String?
        if partsTableCount(from: tableAnswer) == 1 {
            let partsResult = runQuery(workspaceSessionPartsQuery)
            partsAnswer = partsResult.ok ? partsResult.out : nil
        } else {
            partsAnswer = nil
        }
        guard legacyRowIsAuthoritative(tableAnswer: tableAnswer, partsAnswer: partsAnswer) == true else {
            throw SlashCommandError(unreadableVisibleTabRefusal, reason: .targetAmbiguous)
        }
        let query = """
        select json_object('worktree', json_extract(payload, '$.activeWorktreeId'), \
        'tab', json_extract(payload, '$.activeTabId'), \
        'host', json_extract(payload, '$.activeWorkspaceExecutionHostId')) \
        from profile_state_documents where domain = 'workspaceSession'
        """
        let result = runQuery(query)
        guard result.ok else {
            throw SlashCommandError(loc("Could not work out which Orca workspace is on screen (an Orca update may have changed how it stores its state)."), reason: .targetAmbiguous)
        }
        return try active(queryOutput: result.out)
    }

    /// The answer of the query in `active()`: one JSON object with the active workspace, tab and host.
    static func active(queryOutput: String) throws -> Active {
        guard let json = try? JSONSerialization.jsonObject(with: Data(queryOutput.utf8)) as? [String: Any],
              let worktree = json["worktree"] as? String, !worktree.isEmpty else {
            throw SlashCommandError(loc("Could not work out which Orca workspace is on screen (an Orca update may have changed how it stores its state)."), reason: .targetAmbiguous)
        }
        // Orca saves the active workspace's host too (`activeWorkspaceExecutionHostId`, seen 2026-11-25 on Orca 1.4.272 with a paired
        // environment's workspace open). Such a workspace is not in this Orca's lists.
        if OrcaView.isPairedEnvironment(host: json["host"] as? String) {
            throw SlashCommandError(Detector.pairedEnvironmentRefusal, reason: .remoteHost)
        }
        guard let tab = json["tab"] as? String, !tab.isEmpty else {
            throw SlashCommandError(loc("The frontmost Orca tab is not a terminal."), reason: .noAgent)
        }
        return Active(worktreeID: worktree, tabID: tab)
    }

    /// Picks the active terminal of the tab visible on screen from the result of `orca terminal list --include-visual-layouts`.
    ///
    /// `agentIdentity` in the list comes back empty depending on state even for the same session (measured 2026-10-06: null while idle, claude while working).
    /// So first look at the process actually running in front in that terminal (`processAgent`). `agentIdentity` stays as it was after
    /// the agent is stopped (Ctrl+Z) or sent to the background, so on a Mac it is used only for a terminal on another computer, whose processes
    /// cannot be seen from here. A local terminal without an agent in front sends nothing.
    static func target(in payload: [String: Any], active: Active,
                       processAgent: (String) -> AgentProcess? = { _ in nil }) throws -> Target {
        let pane = try pane(in: payload, active: active)
        let found = processAgent(pane.handle)
        #if os(Windows)
        let listed = pane.listedAgent
        #else
        let listed = pane.defaultsAreLocal ? nil : pane.listedAgent
        #endif
        guard let agent = found?.agent ?? listed else {
            if pane.defaultsAreLocal, let named = pane.listedAgent {
                throw SlashCommandError(Switcher.notInFront(named), reason: .noAgent)
            }
            throw SlashCommandError(loc("The frontmost Orca terminal (%@) is not a supported agent session (%@).", pane.label, Agents.displayList), reason: .noAgent).quoting([pane.label])
        }
        var target = Target(host: .orca(handle: pane.handle), agent: agent, label: pane.label)
        target.defaultsAreLocal = pane.defaultsAreLocal
        target.proof = found?.proof ?? (pane.defaultsAreLocal ? .screenOnly : .listedRemote)
        return target
    }

    /// Whether the terminal runs on this computer. Orca lists an SSH workspace's terminals too, with `executionHostId` `ssh:<target>`;
    /// such an agent saves its defaults on that computer, where this app cannot put them back. A list without the field (an older Orca)
    /// is taken as this computer, as before. Measured 2026-11-25: Orca 1.4.273 lists `local` for all 38 terminals of a Mac.
    /// A missing or ambiguous handle gives no location.
    public static func runsHere(payload: [String: Any], handle: String) -> Bool? {
        listedTerminal(in: payload, handle: handle).map(runsHere(terminal:))
    }

    private static func listedTerminal(in payload: [String: Any], handle: String) -> [String: Any]? {
        let matches = (payload["terminals"] as? [[String: Any]] ?? []).filter { $0["handle"] as? String == handle }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func runsHere(terminal: [String: Any]) -> Bool {
        guard let host = terminal["executionHostId"] else { return true }
        if host is NSNull { return true }
        return host as? String == "local"
    }

    /// The active terminal of the tab visible on screen: handle, human-readable name, and the agent the list records (may be absent).
    static func pane(in payload: [String: Any], active: Active) throws -> (handle: String, label: String, listedAgent: Agent?, defaultsAreLocal: Bool) {
        let layouts = payload["visualLayouts"] as? [[String: Any]] ?? []
        guard let layout = layouts.first(where: {
            #if os(Windows)
            return ($0["worktreeId"] as? String).map { WindowsPaths.normalized($0) == WindowsPaths.normalized(active.worktreeID) } ?? false
            #else
            return $0["worktreeId"] as? String == active.worktreeID
            #endif
        }) else {
            throw SlashCommandError(loc("The frontmost Orca workspace has no open terminal."), reason: .noAgent)
        }
        guard let tab = tabs(in: layout["root"]).first(where: { $0["tabId"] as? String == active.tabID }) else {
            throw SlashCommandError(loc("The frontmost Orca tab is not a terminal."), reason: .noAgent)
        }
        let leaves = terminals(in: tab["panes"])
        let activeLeaf = tab["activeLeafId"] as? String
        guard let pane = leaves.first(where: { $0["leafId"] as? String == activeLeaf })
                ?? leaves.first(where: { $0["active"] as? Bool == true }),
              let handle = pane["handle"] as? String,
              let listed = listedTerminal(in: payload, handle: handle) else {
            throw SlashCommandError(loc("Could not find the active terminal in the frontmost Orca tab."), reason: .noAgent)
        }
        let title = (listed["title"] as? String) ?? (pane["title"] as? String) ?? handle
        let folder = (layout["worktreePath"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
        let label = [title, folder].compactMap { $0 }.joined(separator: " · ")
        return (handle, label, (listed["agentIdentity"] as? String).flatMap(Agent.init(rawValue:)), runsHere(terminal: listed))
    }

    /// Collects tabs from the whole tree so they are found even when the tab group is split left and right.
    static func tabs(in node: Any?) -> [[String: Any]] {
        if let array = node as? [Any] { return array.flatMap { tabs(in: $0) } }
        guard let dict = node as? [String: Any] else { return [] }
        var found = dict["tabs"] as? [[String: Any]] ?? []
        for (key, value) in dict where key != "tabs" { found.append(contentsOf: tabs(in: value)) }
        return found
    }

    /// The split terminals inside one tab.
    static func terminals(in node: Any?) -> [[String: Any]] {
        if let array = node as? [Any] { return array.flatMap { terminals(in: $0) } }
        guard let dict = node as? [String: Any] else { return [] }
        if dict["type"] as? String == "terminal", dict["handle"] != nil { return [dict] }
        return dict.values.flatMap { terminals(in: $0) }
    }
}

/// Finds running claude and codex processes by working directory (a fallback for when the Ghostty title cannot tell).
enum AgentProcesses {
    #if os(macOS)
    static func agent(orcaHandle handle: String, entries: [ProcessTable.Entry], parents: [Int32: Int32],
                      isTmux: (Int32) -> Bool,
                      environment: (Int32) -> [String]? = { ProcessTable.commandLine(of: $0)?.environment },
                      device: (Int32) -> UInt32? = { ProcessTable.terminalDevice(of: $0) }) -> Agent? {
        agentProcess(orcaHandle: handle, entries: entries, parents: parents, isTmux: isTmux,
                     environment: environment, device: device)?.agent
    }

    /// The agent that is the foreground job of Orca terminal `handle`. An agent stopped with Ctrl+Z or started with `&` keeps the
    /// terminal's handle but is not what the terminal shows, so it is not counted.
    /// When the same handle is inherited onto another tty (a background/forked agent session or a nested pty such as screen/zellij),
    /// only the terminal's own tty — the single tty whose root process's parent does not already carry the handle — is considered.
    /// If multiple ttys carry the handle and the terminal's own tty cannot be narrowed to one, returns nil.
    static func agentProcess(orcaHandle handle: String, entries: [ProcessTable.Entry], parents: [Int32: Int32],
                             isTmux: (Int32) -> Bool,
                             environment: (Int32) -> [String]? = { ProcessTable.commandLine(of: $0)?.environment },
                             device: (Int32) -> UInt32? = { ProcessTable.terminalDevice(of: $0) }) -> AgentProcess? {
        let marker = "ORCA_TERMINAL_HANDLE=\(handle)"
        // A process inside a tmux pane has the same handle inherited from the server, but it is not on this terminal's screen (detach the client and only a shell shows).
        let withHandle = entries.filter { entry in
            entry.hasTerminal && entry.environment.contains(marker) && !hasAncestor(of: entry.pid, parents: parents, where: isTmux)
        }
        guard !withHandle.isEmpty else { return nil }
        let byDevice = Dictionary(grouping: withHandle, by: \.terminalDevice)
        let entryDevices = Dictionary(entries.map { ($0.pid, $0.terminalDevice) }, uniquingKeysWith: { first, _ in first })
        let entryEnvironments = Dictionary(entries.map { ($0.pid, $0.environment) }, uniquingKeysWith: { first, _ in first })
        func ttyRoot(of pid: Int32, on tty: UInt32) -> Int32 {
            var root = pid
            var hops = 0
            while let parent = parents[root], parent > 1, hops < 64 {
                let parentDevice = entryDevices[parent] ?? device(parent)
                guard parentDevice == tty else { break }
                root = parent
                hops += 1
            }
            return root
        }
        enum TTYOwnership { case own, inherited, unknown }
        func ownership(of tty: UInt32, group: [ProcessTable.Entry]) -> TTYOwnership {
            let roots = Set(group.map { ttyRoot(of: $0.pid, on: tty) })
            var hasOriginRoot = false
            for root in roots {
                guard let parent = parents[root], parent > 1,
                      let parentEnv = entryEnvironments[parent] ?? environment(parent) else { continue }
                if parentEnv.contains(marker) { return .inherited }
                hasOriginRoot = true
            }
            return hasOriginRoot ? .own : .unknown
        }
        let ownEntries: [ProcessTable.Entry]
        if byDevice.count == 1, let (tty, group) = byDevice.first {
            guard ownership(of: tty, group: group) != .inherited else { return nil }
            ownEntries = group
        } else {
            let own = byDevice.filter { ownership(of: $0.key, group: $0.value) == .own }
            guard own.count == 1, let only = own.values.first else { return nil }
            ownEntries = only
        }
        let candidates = ownEntries.filter(\.isForeground)
        return TTYProcesses.outermost(candidates, parents: parents)
    }

    /// The tmux client running as the «foreground job» in Orca terminal `handle`. nil if it cannot be narrowed to one.
    ///
    /// If the tmux server was first started in that terminal, the server inherits that environment variable, so processes in every pane carry the same `ORCA_TERMINAL_HANDLE`.
    /// So a tmux client started again inside a pane (tmux is among its ancestors) is not that terminal's — count only those with no tmux among ancestors.
    static func tmuxClient(orcaHandle handle: String, entries: [ProcessTable.Entry], parents: [Int32: Int32],
                           isTmux: (Int32) -> Bool) -> ProcessTable.Entry? {
        let marker = "ORCA_TERMINAL_HANDLE=\(handle)"
        let found = entries.filter { entry in
            entry.environment.contains(marker) && TTYProcesses.isTmuxClient(entry) && entry.isForeground
                && !hasAncestor(of: entry.pid, parents: parents, where: isTmux)
        }
        return found.count == 1 ? found.first : nil
    }

    #endif

    static func hasAncestor(of pid: Int32, parents: [Int32: Int32], where matches: (Int32) -> Bool) -> Bool {
        var current = parents[pid]
        var hops = 0
        while let ancestor = current, ancestor > 1, hops < 64 {
            if matches(ancestor) { return true }
            current = parents[ancestor]
            hops += 1
        }
        return false
    }

    /// Lines of `ps -axEww -o pid=,ppid=,pgid=,tpgid=,tty=,command=`. Only a process in its terminal's foreground group (`pgid == tpgid`) counts;
    /// a line without those columns counts as nothing.
    static func agent(orcaHandle handle: String, psOutput: String) -> Agent? {
        agentProcess(orcaHandle: handle, psOutput: psOutput, startTime: { _ in nil })?.agent
    }

    static func agentProcess(orcaHandle handle: String, psOutput: String, startTime: (Int32) -> UInt64?) -> AgentProcess? {
        var parents: [String: String] = [:]
        var candidates: [(pid: String, agent: Agent)] = []
        var ttys: Set<String> = []
        let marker = "ORCA_TERMINAL_HANDLE=\(handle)"
        for line in psOutput.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
            guard fields.count == 6 else { continue }
            let pid = String(fields[0])
            parents[pid] = String(fields[1])
            let tty = String(fields[4])
            let rest = String(fields[5])
            guard tty != "??", rest.split(separator: " ").contains(Substring(marker)) else { continue }
            ttys.insert(tty)
            guard let group = Int32(fields[2]), group > 0, Int32(fields[3]) == group,
                  let agent = agent(forCommandLine: rest) else { continue }
            candidates.append((pid, agent))
        }
        guard ttys.count == 1,
              let found = outermost(candidates, parents: parents), let pid = Int32(found.pid) else { return nil }
        return AgentProcess(agent: found.agent, pid: pid, started: startTime(pid) ?? 0)
    }

    /// Of the candidates, the kind of those that are not descendants of another candidate (the outer ones). nil if they do not collapse to one kind.
    static func outermostAgent(_ candidates: [(pid: String, agent: Agent)], parents: [String: String]) -> Agent? {
        outermost(candidates, parents: parents)?.agent
    }

    /// As `outermostAgent`, with the lowest pid among the outer ones of that kind.
    static func outermost(_ candidates: [(pid: String, agent: Agent)], parents: [String: String]) -> (pid: String, agent: Agent)? {
        let pids = Set(candidates.map(\.pid))
        let outermost = candidates.filter { candidate in
            var current = parents[candidate.pid]
            var hops = 0
            while let pid = current, hops < 64 {
                if pids.contains(pid) { return false }
                current = parents[pid]
                hops += 1
            }
            return true
        }
        let kinds = Set(outermost.map(\.agent))
        guard kinds.count == 1 else { return nil }
        return outermost.min { (Int($0.pid) ?? 0) < (Int($1.pid) ?? 0) }
    }

    static func agent(forCommandLine commandLine: String) -> Agent? {
        #if os(Windows)
        return windowsAgent(forCommandLine: commandLine)
        #else
        return nonWindowsAgent(forCommandLine: commandLine)
        #endif
    }

    /// The agent a running process is. For `cursor-agent` and `agent` the file actually running decides (Grok Build's installer links both names to Grok):
    /// looking the name up in this app's PATH could find a different binary than the one the terminal started.
    static func agent(of entry: ProcessTable.Entry) -> Agent? {
        #if os(Windows)
        return windowsAgent(forCommandLine: entry.arguments.joined(separator: " "), executable: entry.executable)
        #else
        return Agents.all.first { $0.matches(arguments: entry.arguments, executable: entry.executable) }?.agent
        #endif
    }

    /// Whether a resolved path is Grok Build's agent host.
    static func isGrokHost(_ real: String) -> Bool {
        #if os(Windows)
        let normalized = WindowsPaths.normalized(real)
        let name = normalized.split(separator: "/").last.map(String.init) ?? ""
        return normalized.contains("/.grok/") || name.hasPrefix("agent-host")
        #else
        return real.contains("/.grok/") || URL(fileURLWithPath: real).lastPathComponent.hasPrefix("agent-host")
        #endif
    }

    static func nonWindowsAgent(forCommandLine commandLine: String) -> Agent? {
        Agents.all.first { $0.matches(commandLine: commandLine) }?.agent
    }

    /// Grok Build 2.0's installer creates a `cursor-agent` command that starts Grok when that name is free (Grok 2.0.8 changelog;
    /// measured 2026-12-03: `~/.local/bin/cursor-agent -> ~/.grok/bin/agent-host`, same screen as `grok`). Cursor's own CLI links
    /// `cursor-agent` into `~/.local/share/cursor-agent/versions/…` instead.
    static func cursorAgentIsGrok(_ command: String, home: String = NSHomeDirectory(),
                                  path: String = ProcessInfo.processInfo.environment["PATH"] ?? "") -> Bool {
        var candidates: [String] = []
        if command.contains("/") {
            candidates = [command.hasPrefix("~/") ? home + command.dropFirst(1) : command]
        } else {
            let folders = path.split(separator: ":").map(String.init) + [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
            candidates = folders.map { $0 + "/" + command }
        }
        guard let found = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else { return false }
        return isGrokHost(URL(fileURLWithPath: found).resolvingSymlinksInPath().path)
    }
}

#if !os(macOS) && !os(Windows)
extension Detector {
    public static func frontmost(willAskAutomation: @escaping () -> Void = {}) throws -> Target {
        throw SlashCommandError(loc("This is not supported on this operating system yet."), reason: .unsupportedApp)
    }

    public static func target(bundleID: String, appName: String, frontPID: Int32? = nil) throws -> Target {
        throw SlashCommandError(loc("This is not supported on this operating system yet."), reason: .unsupportedApp)
    }
}
#endif
