import Foundation

/// Classified state of an agent's terminal screen.
/// A read failure (`nil`) is never represented here — callers must stop instead of converting `nil` into `.unknown`.
public enum AgentScreenState: Equatable, Sendable {
    case input(draft: String, working: Bool)
    case picker(kind: String, rows: [String], cursor: String?, footer: String)
    case confirm(asksFor: String, cursorOnYes: Bool)
    case foreign
    case unknown

    public var isInput: Bool {
        if case .input = self { return true }
        return false
    }

    public var isPicker: Bool {
        if case .picker = self { return true }
        return false
    }

    public var isConfirm: Bool {
        if case .confirm(_, let onYes) = self { return onYes }
        return false
    }
}

/// Pure classifier mapping a screen snapshot into `AgentScreenState`.
/// Each agent's implementation wraps existing detection functions without moving or rewriting their heuristics.
public protocol AgentGrammar: Sendable {
    func classify(_ lines: [String], draft: String?) -> AgentScreenState
}

public extension AgentGrammar {
    func classify(_ lines: [String]) -> AgentScreenState {
        classify(lines, draft: nil)
    }
}

public struct ClaudeGrammar: AgentGrammar {
    public init() {}

    public func classify(_ lines: [String], draft: String? = nil) -> AgentScreenState {
        if let open = Picker.open(lines) {
            return .picker(kind: open.header,
                           rows: open.rows.map(\.label),
                           cursor: open.rows.first(where: \.selected)?.label,
                           footer: open.footer)
        }
        if let header = Picker.headers.first(where: { Picker.clipped(lines, header: $0) }) {
            return .picker(kind: "clipped:\(header)", rows: [], cursor: nil, footer: "")
        }
        if let asks = ClaudeScreen.switchPrompt(lines) {
            return .confirm(asksFor: asks, cursorOnYes: true)
        }
        if Readiness.claudePromptVisible(lines) || ClaudeScreen.typedCommandVisible(lines) {
            return .input(draft: draft ?? ClaudeScreen.promptText(lines) ?? "", working: false)
        }
        return .unknown
    }
}

public struct CodexGrammar: AgentGrammar {
    public init() {}

    public func classify(_ lines: [String], draft: String? = nil) -> AgentScreenState {
        if let open = Picker.open(lines) {
            return .picker(kind: open.header,
                           rows: open.rows.map(\.label),
                           cursor: open.rows.first(where: \.selected)?.label,
                           footer: open.footer)
        }
        if let header = Picker.headers.first(where: { Picker.clipped(lines, header: $0) }) {
            return .picker(kind: "clipped:\(header)", rows: [], cursor: nil, footer: "")
        }
        if Readiness.codexComposerVisible(lines) {
            return .input(draft: draft ?? "", working: false)
        }
        return .unknown
    }
}

public struct GrokGrammar: AgentGrammar {
    public init() {}

    public func classify(_ lines: [String], draft: String? = nil) -> AgentScreenState {
        let resolved = GrokScreen.lines(lines, draft: draft)
        if let picker = GrokScreen.speedPicker(resolved) {
            return .picker(kind: "speed", rows: picker.rows, cursor: picker.cursor, footer: "")
        }
        if GrokScreen.box(resolved) != nil {
            let text = GrokScreen.draft(resolved) ?? ""
            let working = GrokScreen.working(resolved)
            if GrokScreen.idle(resolved) || (!working && !text.isEmpty && !GrokScreen.listAboveBox(resolved)) {
                return .input(draft: text, working: false)
            }
            if working {
                return .input(draft: text, working: true)
            }
        }
        return .unknown
    }
}

public struct AntigravityGrammar: AgentGrammar {
    public init() {}

    public func classify(_ lines: [String], draft: String? = nil) -> AgentScreenState {
        if let picker = AgyScreen.picker(lines) {
            return .picker(kind: "Switch Model",
                           rows: picker.rows.map(\.name),
                           cursor: picker.rows.first(where: \.cursor)?.name,
                           footer: "Keyboard:")
        }
        if let bottom = AgyScreen.bottom(lines) {
            if AgyScreen.idle(lines) || (!bottom.busy && !bottom.input.isEmpty) {
                return .input(draft: bottom.input, working: false)
            }
            if bottom.busy {
                return .input(draft: bottom.input, working: true)
            }
        }
        return .unknown
    }
}

public struct OpenCodeGrammar: AgentGrammar {
    public init() {}

    public func classify(_ lines: [String], draft: String? = nil) -> AgentScreenState {
        if let dialog = OpenCodeScreen.dialog(lines) {
            return .picker(kind: dialog.title,
                           rows: dialog.rows.map(\.text),
                           cursor: dialog.rows.first(where: \.cursor)?.text,
                           footer: "")
        }
        if let title = OpenCodeScreen.dialogTitle(lines) {
            return .picker(kind: title, rows: [], cursor: nil, footer: "")
        }
        if let text = OpenCodeScreen.draft(lines) {
            if OpenCodeScreen.idle(lines) || !text.isEmpty {
                return .input(draft: text, working: false)
            }
        }
        return .unknown
    }
}

public enum AgentGrammars {
    public static func grammar(for agent: Agent) -> any AgentGrammar {
        Agents.driver(for: agent).grammar
    }
}
