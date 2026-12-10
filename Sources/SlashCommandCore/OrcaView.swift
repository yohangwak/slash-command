import Foundation

/// Reads the visible tab in Orca through accessibility (AX) and matches it against the terminal list.
/// The tab strip supplies the active marker and the order of visible titles. The terminal list supplies the workspace and terminal tab IDs.
/// Since Orca 1.4.255 the state database row the app used to read no longer follows the visible tab when you switch (first measured on 1.4.256, 2026-11-11), so on a Mac this is the window-backed source (runtime `worktree.ps` also reports `isActive`, behind Orca's session-save delay).
public enum OrcaView {
    public struct Strip: Equatable, Sendable {
        /// The titles in the tab strip (from the left). `truncated` is true if a title is cut off.
        public struct Tab: Equatable, Sendable {
            public let title: String
            public let truncated: Bool
            public let active: Bool
            /// True when a close button inside the tab names its title, as on a terminal or chat tab. A browser tab's close
            /// button has no label and a file tab's says only "Close tab".
            public let closeNamesTitle: Bool

            public init(title: String, truncated: Bool, active: Bool, closeNamesTitle: Bool = true) {
                self.title = title
                self.truncated = truncated
                self.active = active
                self.closeNamesTitle = closeNamesTitle
            }
        }

        /// A tab group's frame on screen (`group/tab-group`) and the tabs inside it.
        public struct Group: Equatable, Sendable {
            public let tabs: Int
            /// Whether the frame shows the focus mark (`border-b-accent`). nil when it was not read.
            public let focused: Bool?
            public init(tabs: Int, focused: Bool?) { self.tabs = tabs; self.focused = focused }
        }

        public let tabs: [Tab]
        /// Worktree ids of the sidebar rows marked as the current page (`aria-current="page"`). One when the sidebar shows the visible
        /// workspace; none when the sidebar is hidden or that row is scrolled out of the list.
        public let currentWorkspaces: [String]
        /// The execution host each of those rows names (`currentWorkspaceHost(domID:)`), in the same order; nil where a row names none
        /// this reader knows.
        public let currentHosts: [String?]
        /// The group frames that hold tabs, in document order. Tabs outside any frame are counted in `ungroupedTabs`.
        public let groups: [Group]
        public let ungroupedTabs: Int

        public init(tabs: [Tab], currentWorkspaces: [String] = [], currentHosts: [String?]? = nil, groups: [Group] = [],
                    ungroupedTabs: Int? = nil) {
            self.tabs = tabs
            self.currentWorkspaces = currentWorkspaces
            self.currentHosts = currentHosts ?? currentWorkspaces.map { _ in nil }
            self.groups = groups
            self.ungroupedTabs = ungroupedTabs ?? tabs.count - groups.reduce(0) { $0 + $1.tabs }
        }
    }

    /// Counts from one read of Orca's tab strip, for the log: when a hotkey is refused and in the app's check after Orca starts.
    /// Numbers and yes/no only — never a title, a worktree id or any other text from the screen.
    public struct StripStats: Equatable, Sendable {
        /// Windows the read walked (`AXWindows`, or the focused or main window when that list is empty).
        public var windows = 0
        /// Elements visited under them.
        public var elements = 0
        /// Whether a web page (`AXWebArea`) is in the window: yes when tabs were found, looked up only when none were, nil when not
        /// looked up (no window).
        public var webPage: Bool?
        /// Whether the walk stopped at its element limit, in which case nothing it found is used.
        public var cut = false
        public var tabs = 0
        /// Tabs with the active mark (one per tab group).
        public var activeMarks = 0
        /// Tab group frames.
        public var groups = 0
        /// Sidebar rows marked as the current page.
        public var currentRows = 0

        public init() {}

        public init(strip: Strip, windows: Int, elements: Int) {
            self.windows = windows
            self.elements = elements
            webPage = strip.tabs.isEmpty ? nil : true
            tabs = strip.tabs.count
            activeMarks = strip.tabs.filter(\.active).count
            groups = strip.groups.count
            currentRows = strip.currentWorkspaces.count
        }

        /// Orca has a window and no web page in it: the page is not built yet (`StripReading.pageNotReady`).
        public var windowWithoutPage: Bool { windows > 0 && webPage == false }

        public var summary: String {
            func answer(_ value: Bool?) -> String { value.map { $0 ? "yes" : "no" } ?? "unknown" }
            return "windows \(windows) · elements \(elements) · web page \(answer(webPage)) · cut \(answer(cut)) · tabs \(tabs) · "
                + "active \(activeMarks) · groups \(groups) · sidebar current \(currentRows)"
        }

        /// The line for a refused hotkey: Orca's version, what the reader concluded (`outcome`, a fixed word from this code) and the
        /// counts. The version is cut down to the characters a version has, so nothing else from Orca's files can reach the log.
        public static func diagnostic(orcaVersion: String?, outcome: String, stats: StripStats) -> String {
            "Orca \(cleanVersion(orcaVersion)) · \(outcome) · \(stats.summary)"
        }

        public static func cleanVersion(_ version: String?) -> String {
            let allowed = Set("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-+")
            let kept = String((version ?? "").filter { allowed.contains($0) }.prefix(32))
            return kept.isEmpty ? "?" : kept
        }
    }

    /// An element that is a tab group's frame: whether it shows the focus mark, and whether it could (a frame Orca draws without its
    /// bottom border never shows it).
    public enum GroupMark: Equatable, Sendable {
        case frame(focused: Bool, canShowFocus: Bool)
    }

    public enum Resolution: Equatable, Sendable {
        /// The strip has zero or more than one active marker.
        case noActiveTab
        case tab(OrcaState.Active)
        case chat(worktreeID: String, sessionID: String, agent: String)
        /// Another tab shares the focused chat's title.
        case chatTitleNotUnique
        /// Another tab shows the title of the focused terminal.
        case terminalTitleNotUnique
        /// More than one workspace has the same order of tab titles.
        case ambiguous([String])
        /// No workspace has exactly these tabs (with file, browser or chat tabs open, or tabs split into groups, the session list decides).
        case noMatch
        /// The strip matches the visible workspace's tabs, and the visible tab is not a terminal (a browser or file tab).
        case notATerminal
    }

    /// One tab of a workspace, in strip order, as Orca's session list names it.
    public enum TabKind: Equatable, Sendable {
        case terminal(tabID: String)
        case chat(sessionID: String, agent: String, title: String)
        /// A browser or file tab: listed with its kind. On screen its close button does not name its title.
        case other
        /// An id in the tab order that the list's tabs do not describe, such as a chat on older Orca versions.
        case unlisted
    }

    /// A workspace's tabs as Orca's session list gives them: its tab groups in the order their strips are drawn, each group's tabs in strip
    /// order with the place of its active tab, and the group that has focus.
    public struct SessionTabs: Equatable, Sendable {
        public struct Group: Equatable, Sendable {
            public let kinds: [TabKind]
            public let active: Int
            public init(kinds: [TabKind], active: Int) { self.kinds = kinds; self.active = active }
        }
        public let groups: [Group]
        public let focused: Int
        public init(groups: [Group], focused: Int) { self.groups = groups; self.focused = focused }
    }

    /// Reads Orca's `session.tabs.list` (measured on Orca 1.4.258, 2026-11-14). `tabGroups` gives each group's `tabOrder` and `activeTabId`;
    /// A browser, file or structured chat is listed under its own id, a terminal once per pane with `parentTabId` set to the tab id.
    /// Tabs split side by side are groups: Orca draws one strip per group, the layout tree's `first` before its `second`, and marks the
    /// active tab of every group the same way, so the group with focus comes from `activeGroupId`. nil when the answer is not that
    /// shape — the wrong workspace, no tab group, a layout that does not name each group once, a group without an active tab, a
    /// focused group it does not list, or a top-level active tab that is not the focused group's — and then nothing is known.
    public static func sessionTabs(session: [String: Any], visibleWorktree: String) -> SessionTabs? {
        guard session["worktree"] as? String == visibleWorktree,
              let groups = session["tabGroups"] as? [[String: Any]], !groups.isEmpty,
              let tabs = session["tabs"] as? [[String: Any]] else { return nil }
        let ids = groups.compactMap { $0["id"] as? String }
        guard ids.count == groups.count, Set(ids).count == ids.count else { return nil }
        let order: [String]
        if let layout = session["tabGroupLayout"] {
            guard let drawn = groupOrder(layout), drawn.count == ids.count, Set(drawn) == Set(ids) else { return nil }
            order = drawn
        } else {
            guard ids.count == 1 else { return nil }
            order = ids
        }
        var result: [SessionTabs.Group] = []
        for id in order {
            guard let group = groups.first(where: { $0["id"] as? String == id }),
                  let tabOrder = group["tabOrder"] as? [String], !tabOrder.isEmpty, Set(tabOrder).count == tabOrder.count,
                  let activeID = group["activeTabId"] as? String, let active = tabOrder.firstIndex(of: activeID) else { return nil }
            var kinds: [TabKind] = []
            for id in tabOrder {
                if tabs.contains(where: { $0["type"] as? String == "terminal" && $0["parentTabId"] as? String == id }) {
                    kinds.append(.terminal(tabID: id))
                } else if let tab = tabs.first(where: { $0["id"] as? String == id }) {
                    // A tab listed under its id must say what it is, and a terminal listed that way is not the shape above.
                    guard let type = tab["type"] as? String, !type.isEmpty, type != "terminal" else { return nil }
                    if type == "agent-session" {
                        guard let sessionID = tab["sessionId"] as? String, !sessionID.isEmpty,
                              let agent = tab["agent"] as? String, !agent.isEmpty,
                              let title = tab["title"] as? String, !title.isEmpty else { return nil }
                        kinds.append(.chat(sessionID: sessionID, agent: agent, title: title))
                    } else {
                        kinds.append(.other)
                    }
                } else {
                    kinds.append(.unlisted)
                }
            }
            result.append(.init(kinds: kinds, active: active))
        }
        guard let focusedID = session["activeGroupId"] as? String, let focused = order.firstIndex(of: focusedID) else { return nil }
        // The workspace's active tab must be the focused group's (a terminal's is named `tabId::leafId`).
        if let top = session["activeTabId"] as? String {
            let group = groups.first(where: { $0["id"] as? String == focusedID })
            guard let id = group?["activeTabId"] as? String, top == id || top.hasPrefix(id + "::") else { return nil }
        }
        return SessionTabs(groups: result, focused: focused)
    }

    /// The group ids of a layout tree in the order Orca draws their strips: a leaf's group, or a split's `first` then its `second`.
    static func groupOrder(_ node: Any?) -> [String]? {
        guard let node = node as? [String: Any] else { return nil }
        switch node["type"] as? String {
        case "leaf": return (node["groupId"] as? String).map { [$0] }
        case "split":
            guard let first = groupOrder(node["first"]), let second = groupOrder(node["second"]) else { return nil }
            return first + second
        default: return nil
        }
    }

    /// Matches the strip of the workspace the sidebar shows against that workspace's tabs in Orca's session list, so a workspace with
    /// browser, file or chat tabs open, or tabs split into groups side by side, can be read too. Exact as before: the strip has as many tabs
    /// as the list, each group's active tab is marked at its place and no other tab is, every terminal is at its place with its title (the
    /// terminal list's), and the list has every terminal the terminal list has. Chat tabs must also show their listed titles in the
    /// right place. Browser and file tabs must not look like a terminal tab.
    ///
    /// The strip and the list are read one after the other, and the list is published a moment after the screen changes, so a tab can
    /// move or another can be chosen in between (Pullfrog #60, #61). The answer is the list's own active tab of the focused group; the
    /// strip must show that same place active in every group, show the same group focused, and show every terminal's title at its place
    /// only, so tabs that look alike cannot trade places unseen.
    public static func resolve(strip: Strip, layouts: [[String: Any]], session: SessionTabs) -> Resolution {
        guard strip.tabs.contains(where: \.active) else { return .noActiveTab }
        let kinds = session.groups.flatMap(\.kinds)
        guard strip.currentWorkspaces.count == 1, let visible = strip.currentWorkspaces.first,
              kinds.count == strip.tabs.count else { return .noMatch }
        let layout = layouts.first { $0["worktreeId"] as? String == visible }
        // With more than one group, the focused one must be the one the screen shows focused: the session list is published a
        // moment after a change (about 16 ms in Orca 1.4.258), and both groups' active tabs stay marked when focus moves.
        if session.groups.count > 1 {
            let shown = strip.groups.filter { $0.tabs > 0 }
            guard strip.ungroupedTabs == 0, shown.map(\.tabs) == session.groups.map(\.kinds.count),
                  shown.map(\.focused) == session.groups.indices.map({ $0 == session.focused }) else { return .noMatch }
        }
        var marked = Array(repeating: false, count: kinds.count)
        var offset = 0, target = 0
        for (index, group) in session.groups.enumerated() {
            marked[offset + group.active] = true
            if index == session.focused { target = offset + group.active }
            offset += group.kinds.count
        }
        guard strip.tabs.map(\.active) == marked else { return .noMatch }
        // A workspace with only chats may have no terminal layout.
        let terminals = OrcaState.tabs(in: layout?["root"])
        let listed = kinds.compactMap { kind -> String? in if case .terminal(let id) = kind { return id } else { return nil } }
        guard listed.count == terminals.count, Set(listed).count == listed.count,
              Set(listed) == Set(terminals.compactMap { $0["tabId"] as? String }) else { return .noMatch }
        var terminalTitles: [Int: String] = [:]
        for (index, (kind, shown)) in zip(kinds, strip.tabs).enumerated() {
            switch kind {
            case .terminal(let id):
                guard shown.closeNamesTitle, let terminal = terminals.first(where: { $0["tabId"] as? String == id }),
                      let title = terminal["title"] as? String, titlesMatch(title, shown) else { return .noMatch }
                terminalTitles[index] = title
            case .other:
                guard !shown.closeNamesTitle else { return .noMatch }
            case .chat(_, _, let title):
                guard shown.closeNamesTitle, titlesMatch(title, shown) else { return .noMatch }
            case .unlisted:
                // An unlisted chat must still be readable, so a pinned terminal cannot stand at its place unseen (Pullfrog #61).
                guard shown.closeNamesTitle, !shown.title.isEmpty else { return .noMatch }
            }
        }
        if case .chat(_, _, let title) = kinds[target],
           terminalTitles.values.contains(where: { titlesMatch($0, strip.tabs[target]) }) ||
           strip.tabs.indices.contains(where: { $0 != target && titlesMatch(title, strip.tabs[$0]) }) {
            return .chatTitleNotUnique
        }
        // No other tab may show the target terminal's title. While the list catches up, lookalike tabs could swap unseen (Pullfrog #60,
        // #61), which can only matter when one of them is the target: a target whose title no other tab shows is proven by that title
        // at its marked place, however the lookalikes elsewhere are arranged. A Claude chat and a Claude terminal that Orca names after the
        // same first message are such a pair (2026-11-24); refusing every tab of their workspace for it left a Codex tab beside them stuck.
        if let title = terminalTitles[target],
           strip.tabs.indices.contains(where: { $0 != target && titlesMatch(title, strip.tabs[$0]) }) {
            return .terminalTitleNotUnique
        }
        switch kinds[target] {
        case .terminal(let id):
            return .tab(OrcaState.Active(worktreeID: visible, tabID: id))
        case .chat(let sessionID, let agent, _):
            return .chat(worktreeID: visible, sessionID: sessionID, agent: agent)
        case .other, .unlisted:
            return .notATerminal
        }
    }

    // MARK: - Matching (pure functions)

    /// For comparing titles: lowercase, and anything that is not a letter or digit becomes a single space (AX reads symbols like `-` as a space).
    static func normalized(_ text: String) -> String {
        var out = ""
        var lastSpace = true
        for scalar in text.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
                lastSpace = false
            } else if !lastSpace {
                out.append(" ")
                lastSpace = true
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    static func titlesMatch(_ listed: String, _ shown: Strip.Tab) -> Bool {
        let a = normalized(listed)
        let b = normalized(shown.title)
        // A title with no letters or digits proves nothing, and an unreadable tab has an empty title: neither matches anything, even another
        // empty or missing title (Pullfrog #57).
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        // Long titles are cut off on screen. If it comes with an ellipsis (`...`) it is enough to match the part before it; and in the 2026-10-07 measurement some titles come with only the leading part, with no ellipsis
        // (a 96-character title came through only up to "...HANDOFF 2026 10 06"). In that case a prefix match is accepted only for 12 or more characters —
        // so that short titles (`initial` vs `initial 2`) do not get mixed up. In any case the tab count and "all" tab titles must match together.
        guard !b.isEmpty, a.hasPrefix(b) else { return false }
        return shown.truncated || b.count >= 12
    }

    /// Matches the tab strip against the layout (`visualLayouts` of `terminal.list`). Both the tab count and the order of titles must be the same.
    /// When the strip names the visible workspace (from the sidebar), only that workspace's layout is compared: titles alone cannot prove
    /// that a workspace is visible — a visible `Terminal 1` + file tab `README.md` also matches a hidden workspace with two terminals of those titles.
    ///
    /// Exact, not "the terminal tabs appear somewhere in the strip": the strip does not say which of its tabs are terminals, so a looser match
    /// lets a hidden workspace with fewer tabs (a lone "Terminal 1") stand in for the visible one, or a file tab with a terminal's title
    /// stand in for that terminal — and a hidden terminal has an input box too. If there is more than one candidate it is "ambiguous".
    public static func resolve(strip: Strip, layouts: [[String: Any]]) -> Resolution {
        let activeIndices = strip.tabs.indices.filter { strip.tabs[$0].active }
        guard activeIndices.count == 1, let activeIndex = activeIndices.first else { return .noActiveTab }
        let visible = strip.currentWorkspaces.count == 1 ? strip.currentWorkspaces.first : nil
        var candidates: [(worktree: String, tabID: String)] = []
        for layout in layouts {
            guard let worktree = layout["worktreeId"] as? String, visible == nil || worktree == visible else { continue }
            let tabs = OrcaState.tabs(in: layout["root"])
            guard tabs.count == strip.tabs.count else { continue }
            let same = zip(tabs, strip.tabs).allSatisfy { titlesMatch($0.0["title"] as? String ?? "", $0.1) }
            guard same, let tabID = tabs[activeIndex]["tabId"] as? String else { continue }
            candidates.append((worktree, tabID))
        }
        switch candidates.count {
        case 0: return .noMatch
        case 1: return .tab(OrcaState.Active(worktreeID: candidates[0].worktree, tabID: candidates[0].tabID))
        default: return .ambiguous(candidates.map(\.worktree))
        }
    }

    /// Walks the tree from top to bottom, siblings in turn, and collects tab buttons. Does not look inside a tab button.
    ///
    /// RED: this tree is sometimes "not a tree": under Orca's window the app element comes out again as a child, continuing endlessly
    /// (measured 2026-10-12 on a test Mac: `AXApplication > AXApplication > …`, the stack overflowed at a depth of 65,000 and the program died).
    /// So it does not enter an element it has already seen, and it also sets limits on depth and element count.
    /// If a limit is hit, there may be a tab it did not see, so the answer is "unknown" (nil) — a tab is not picked from a partially read tab strip.
    static func tabs<N: Hashable>(from roots: [N], seen: Set<N> = [], maxDepth: Int = 150, maxNodes: Int = 30_000,
                                  label: (N) -> String, classes: (N) -> [String], children: (N) -> [N]) -> [Strip.Tab]? {
        strip(from: roots, seen: seen, maxDepth: maxDepth, maxNodes: maxNodes,
              tab: { tab(fromLabel: label($0), classes: classes($0)) },
              currentWorkspace: { _ in nil }, children: children)?.tabs
    }

    /// The same walk, also collecting the sidebar rows marked as the current page (`currentWorkspace` returns their worktree id).
    /// `tab` returns the tab an element is, or nil if it is not a tab button.
    /// `group` says whether an element is a tab group's frame and whether it shows focus; the tabs found inside a frame belong to it
    /// (the innermost frame, if frames nest).
    static func strip<N: Hashable>(from roots: [N], seen: Set<N> = [], maxDepth: Int = 150, maxNodes: Int = 30_000,
                                   tab: (N) -> Strip.Tab?, currentWorkspace: (N) -> String?,
                                   currentHost: (N) -> String? = { _ in nil },
                                   group: (N) -> GroupMark? = { _ in nil },
                                   children: (N) -> [N]) -> Strip? {
        var seen = seen
        var tabs: [Strip.Tab] = []
        var workspaces: [String] = []
        var hosts: [String?] = []
        var frames: [(tabs: Int, focused: Bool, canShow: Bool)] = []
        var ungrouped = 0
        var current: Int?
        var cut = false
        func visit(_ node: N, depth: Int) {
            guard !cut, seen.insert(node).inserted else { return }
            guard depth <= maxDepth, seen.count <= maxNodes else { cut = true; return }
            if let tab = tab(node) {
                tabs.append(tab)
                if let current { frames[current].tabs += 1 } else { ungrouped += 1 }
                return
            }
            if let workspace = currentWorkspace(node) {
                workspaces.append(workspace)
                hosts.append(currentHost(node))
            }
            let outer = current
            if case .frame(let focused, let canShow) = group(node) {
                frames.append((0, focused, canShow))
                current = frames.count - 1
            }
            for child in children(node) { visit(child, depth: depth + 1) }
            current = outer
        }
        for root in roots { visit(root, depth: 0) }
        guard !cut else { return nil }
        // The focused frame is the one with the mark. With none marked, it is a frame that cannot show it — known only when exactly one
        // frame with tabs is such a frame.
        let shown = frames.filter { $0.tabs > 0 }
        let marked = shown.filter(\.focused).count
        let unable = shown.filter { !$0.canShow }.count
        let groups = frames.map { frame -> Strip.Group in
            switch (marked, unable) {
            case (1, _): return Strip.Group(tabs: frame.tabs, focused: frame.focused)
            case (0, 1): return Strip.Group(tabs: frame.tabs, focused: !frame.canShow)
            default: return Strip.Group(tabs: frame.tabs, focused: nil)
            }
        }
        return Strip(tabs: tabs, currentWorkspaces: workspaces, currentHosts: hosts, groups: groups, ungroupedTabs: ungrouped)
    }

    /// Orca 1.4.258 draws each tab group in a frame with the class `group/tab-group`. With tabs split into groups, a frame has
    /// `border-b` unless its bottom border is left out (a group with another below it), and the focused group's frame also has
    /// `border-b-accent` — only when it has `border-b` (`a&&!x&&!w`, the same condition). Measured 2026-11-14 on a Mac with two and
    /// three groups: the mark moved with each click and matched `activeGroupId` every time; with the upper of two stacked groups
    /// focused, no frame had it and that frame was the only one without `border-b`. The tab actions' own unfocused mark (`opacity-50`)
    /// is on a box accessibility leaves out, so it cannot be read.
    static func groupMark(classes: [String]) -> GroupMark? {
        guard classes.contains("group/tab-group") else { return nil }
        return .frame(focused: classes.contains("border-b-accent"), canShowFocus: classes.contains("border-b"))
    }

    /// A sidebar row's DOM id is `worktree-list-option-<project>:<host>|<worktree id>` (percent-encoded; measured on Orca 1.4.256).
    /// Returns the worktree id when the row is the current page.
    static func currentWorkspace(domID: String?, ariaCurrent: String?) -> String? {
        guard ariaCurrent == "page", let raw = domID, let id = raw.removingPercentEncoding,
              id.hasPrefix("worktree-list-option-"), let bar = id.lastIndex(of: "|") else { return nil }
        let worktree = String(id[id.index(after: bar)...])
        return worktree.isEmpty ? nil : worktree
    }

    /// The execution host a sidebar row's DOM id names just before its worktree id: `local`, `ssh:<target>` or `runtime:<environment>`.
    /// Orca keeps a row per copy of a workspace on each host, keyed `<section>:<host>|<worktree id>`, and encodes the host's own
    /// characters, so after one decoding the first `|` ends the host and a host has at most one `:` (measured 2026-11-25 on Orca
    /// 1.4.273: 29 rows `…:local|…` and 6 rows `…:runtime:<environment id>|<worktree id>` for workspaces in a paired environment).
    /// nil for anything else, so an unknown shape never reads as another computer.
    static func currentWorkspaceHost(domID: String?) -> String? {
        guard let raw = domID, let id = raw.removingPercentEncoding, id.hasPrefix("worktree-list-option-"),
              let bar = id.firstIndex(of: "|") else { return nil }
        let parts = id[id.index(id.startIndex, offsetBy: "worktree-list-option-".count)..<bar].split(separator: ":", omittingEmptySubsequences: false)
        guard let last = parts.last, !last.isEmpty else { return nil }
        if last == "local" { return "local" }
        guard parts.count >= 2, ["runtime", "ssh"].contains(parts[parts.count - 2]) else { return nil }
        return "\(parts[parts.count - 2]):\(last)"
    }

    /// Whether the host is a paired Orca environment: another computer running its own Orca, whose terminals this Orca's runtime
    /// does not list, read or write (`terminal.list` names it under `hostScope.omittedHostIds`; only `orca --environment` reaches it).
    public static func isPairedEnvironment(host: String?) -> Bool {
        host?.hasPrefix("runtime:") ?? false
    }

    /// A tab button of the form `"<state> <title> Close tab <title>"`. The title is the part after "Close tab ".
    /// Only English Orca labels its tabs this way; `tab(classes:texts:buttonLabels:)` reads a tab in any language.
    static func tab(fromLabel label: String, classes: [String]) -> Strip.Tab? {
        guard let range = label.range(of: "Close tab ", options: .backwards) else { return nil }
        let (title, truncated) = withoutEllipsis(String(label[range.upperBound...]))
        return Strip.Tab(title: title, truncated: truncated, active: isActive(classes))
    }

    /// The class names Orca 1.4.256–1.4.296 put on every tab button: `bg-tab-active` on the visible tab, `bg-tab-inactive` on the others.
    static let tabClasses: Set<String> = ["bg-tab-active", "bg-tab-inactive"]
    /// The class names Orca 1.4.297+ put on every pill-styled tab button alongside `h-pill`.
    /// Requiring `h-pill` excludes sidebar/rail buttons that reuse `bg-pill-active-bg` / `bg-pill-bg` with `h-7` or `size-7`.
    static let pillTabClasses: Set<String> = ["bg-pill-active-bg", "bg-pill-bg"]

    /// Whether an element's DOM class list marks it as an Orca tab button (either legacy tab styling or 1.4.297+ pill tabs).
    static func isTabElement(classes: [String]) -> Bool {
        if !tabClasses.isDisjoint(with: classes) { return true }
        return classes.contains("h-pill") && !pillTabClasses.isDisjoint(with: classes)
    }

    /// A tab button read from its parts, in any interface language.
    ///
    /// Orca 1.4.257 translates its interface, and the close button's label with it, with the title in a different place per language
    /// (measured 2026-11-13 in its catalogs: ko `탭 닫기 <title>`, de `Tab <title> schließen`, ja `タブ <title> を閉じる`, tr `<title> sekmesini kapat`).
    /// So nothing here looks for words. An element is a tab when it has Orca's tab class, and its title is a text of its own that a button
    /// inside it (the close button) also names, as a whole run of words. Orca shows the title without its leading status marks (`✳`, spinners),
    /// which comparison ignores anyway (`normalized`).
    /// - Parameters:
    ///   - texts: the texts directly inside the element (`AXStaticText` values).
    ///   - buttonLabels: the labels of the buttons directly inside it.
    static func tab(classes: [String], texts: [String], buttonLabels: [String]) -> Strip.Tab? {
        guard isTabElement(classes: classes) else { return nil }
        let labels = buttonLabels.map { " \(normalized($0)) " }
        let named = texts.map(withoutEllipsis).filter { text in
            let words = normalized(text.title)
            return !words.isEmpty && labels.contains { $0.contains(" \(words) ") }
        }
        // A status text could also be named by the button if the title contains it; the title is the longest.
        guard let title = named.max(by: { $0.title.count < $1.title.count }) else { return nil }
        return Strip.Tab(title: title.title, truncated: title.truncated, active: isActive(classes))
    }

    /// The tab an element is, or nil if it is not a tab. An element with Orca's tab class is always a tab: read from its parts, else from
    /// its English label, else as a tab with no title. That tab is counted and matches no terminal, so the strip cannot match without it
    /// (a pinned tab has no close button; a file tab's close button names no title). Leaving it out could let the other tabs match a
    /// workspace and pick a hidden terminal.
    static func tab(classes: [String], texts: [String], buttonLabels: [String], label: String) -> Strip.Tab? {
        if !isTabElement(classes: classes) {
            guard pillTabClasses.isDisjoint(with: classes) else { return nil }
            return tab(fromLabel: label, classes: classes)
        }
        return tab(classes: classes, texts: texts, buttonLabels: buttonLabels)
            ?? tab(fromLabel: label, classes: classes)
            ?? Strip.Tab(title: "", truncated: false, active: isActive(classes), closeNamesTitle: false)
    }

    private static func isActive(_ classes: [String]) -> Bool {
        classes.contains("text-foreground")
            || classes.contains("text-tab-active-foreground")
            || (classes.contains("h-pill") && classes.contains("bg-pill-active-bg"))
    }

    private static func withoutEllipsis(_ text: String) -> (title: String, truncated: Bool) {
        for ellipsis in ["...", "…"] where text.hasSuffix(ellipsis) {
            return (String(text.dropLast(ellipsis.count)), true)
        }
        return (text, false)
    }

}
