import Foundation

/// The model menu of Settings for agents that keep no model list on disk (Cursor Agent, Antigravity).
/// Only when the person presses Refresh Model Lists, the app runs that agent's own command (`cursor-agent models`, `agy models`) — the same one
/// `slashcommand run` uses — and keeps the names it printed. That command asks the agent's service, signed in as the person; the app opens no connection
/// and sends nothing of its own. No prompt is sent and no model is run.
public enum ModelLists {
    /// The agents whose list can be refreshed, in menu order.
    public static let agents: [Agent] = [.cursor, .antigravity]

    /// The names in the order the command printed them, each once (effort and Fast variants of one model are one name).
    public static func names(agent: Agent, listing: String) -> [String] {
        let all: [String]
        switch agent {
        case .cursor: all = Launch.cursorRows(listing: listing).map(\.name)
        case .antigravity: all = Launch.antigravityRows(listing: listing).map(\.name)
        default: return []
        }
        var seen: Set<String> = []
        return all.filter { !$0.isEmpty && seen.insert(Launch.key($0)).inserted }
    }

    public enum Outcome: Equatable, Sendable {
        case names([String])
        case notInstalled
        case failed(String)
    }

    /// Runs each agent's list command concurrently. `locate` finds the executable, `run` runs it (both replaceable in tests).
    public static func ask(_ agents: [Agent] = ModelLists.agents,
                           locate: @escaping (String) -> String? = { Proc.locate($0) },
                           run: @escaping (String, [String]) -> ProcResult = { Proc.run($0, $1, timeout: 30) }) -> [Agent: Outcome] {
        let lock = NSLock()
        var outcomes: [Agent: Outcome] = [:]
        let headers: Set<String> = ["available models", "fetching available models..."]
        DispatchQueue.concurrentPerform(iterations: agents.count) { index in
            let agent = agents[index]
            let outcome: Outcome
            if let command = Launch.listing(agent: agent), let exe = locate(command[0]) {
                let result = run(exe, Array(command.dropFirst()))
                if result.timedOut {
                    outcome = .failed(loc("timed out"))
                } else {
                    let found = result.ok ? names(agent: agent, listing: result.out) : []
                    if found.isEmpty {
                        // The reason is the first useful line the command printed (it may say to sign in), cut short. It is never logged.
                        let lines = (result.err + "\n" + result.out)
                            .split(whereSeparator: \.isNewline)
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                        let first = lines.first { !headers.contains($0.lowercased()) } ?? lines.first
                        outcome = .failed(String((first ?? loc("no models listed")).prefix(120)))
                    } else {
                        outcome = .names(found)
                    }
                }
            } else {
                outcome = .notInstalled
            }
            lock.lock()
            outcomes[agent] = outcome
            lock.unlock()
        }
        return outcomes
    }

    /// Next to the presets file: `~/.config/slashcommand/model-lists.json`. If the presets file itself has that name
    /// (`SLASHCOMMAND_CONFIG`), `<presets file>.model-lists.json`, so the two never share a path.
    public static var defaultURL: URL { url(besides: ConfigStore.defaultURL) }

    static func url(besides presets: URL) -> URL {
        let url = presets.deletingLastPathComponent().appendingPathComponent("model-lists.json")
        // Compared without case: the usual Mac volume treats `Model-Lists.json` and `model-lists.json` as one file.
        let same = url.standardizedFileURL.path.lowercased() == presets.standardizedFileURL.path.lowercased()
        return same ? presets.appendingPathExtension("model-lists.json") : url
    }

    /// `kind` marks the file as ours: a presets file (or any other JSON) never reads as a model list, so it is never written over.
    struct File: Codable {
        static let marker = "slashcommand-model-lists"
        var kind = File.marker
        var version = 1
        var lists: [String: [String]]
        var agentLists: [Agent: [String]] {
            var result: [Agent: [String]] = [:]
            for (key, names) in lists {
                if let agent = Agent(rawValue: key), ModelLists.agents.contains(agent), !names.isEmpty { result[agent] = names }
            }
            return result
        }
        static func read(_ data: Data) -> File? {
            guard let file = try? JSONDecoder().decode(File.self, from: data), file.kind == marker else { return nil }
            return file
        }
    }

    /// The saved lists. Empty if there is no file or it cannot be read; the built-in lists are used then.
    public static func load(from url: URL = ModelLists.defaultURL) -> [Agent: [String]] {
        guard let data = try? Data(contentsOf: url), let file = File.read(data) else { return [:] }
        return file.agentLists
    }

    /// Saves the lists that were read; an agent whose command failed keeps the list it had.
    @discardableResult
    public static func save(_ outcomes: [Agent: Outcome], to url: URL = ModelLists.defaultURL) throws -> [Agent: [String]] {
        // A file at that path that is not a model list (or cannot be read) is someone else's; it is left alone. Only a missing file is created.
        var lists: [Agent: [String]] = [:]
        let existed = FileManager.default.fileExists(atPath: url.path)
        if existed {
            let data = try Data(contentsOf: url)
            guard let file = File.read(data) else { throw SlashCommandError(loc("%@ is not a model list file; it was left as it is.", url.path)) }
            lists = file.agentLists
        }
        for (agent, outcome) in outcomes { if case .names(let names) = outcome { lists[agent] = names } }
        guard existed || !lists.isEmpty else { return lists }
        let file = File(lists: Dictionary(uniqueKeysWithValues: lists.map { ($0.key.rawValue, $0.value) }))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(file).write(to: url, options: .atomic)
        return lists
    }
}
