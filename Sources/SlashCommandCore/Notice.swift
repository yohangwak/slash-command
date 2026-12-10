import Foundation

/// Pure HUD notice formatting for switch results, failures, and in-progress states.
/// Keeps presentation decisions testable in `SlashCommandCore` without launching AppKit.
public struct Notice: Equatable, Sendable {
    public let title: String
    public let lines: [String]
    /// Display duration in seconds. `nil` stays visible until replaced or hidden.
    public let seconds: TimeInterval?

    public init(title: String, lines: [String], seconds: TimeInterval?) {
        self.title = title
        self.lines = lines
        self.seconds = seconds
    }

    public var detail: String {
        lines.joined(separator: "\n")
    }

    /// Formatted target line: `Claude Code · Orca · tab`.
    public static func targetLine(_ target: Target) -> String {
        "\(target.agent.displayName) · \(target.host.appName) · \(target.label)"
    }

    /// Short title for each failure reason (shown as the first line of the notice).
    public static func reasonTitle(for reason: SlashCommandError.Reason) -> String {
        switch reason {
        case .unsupportedApp: return loc("Not a supported terminal")
        case .noAgent: return loc("No agent in this terminal")
        case .targetAmbiguous: return loc("Can't tell which tab")
        case .needsAccessibility, .needsAutomation: return loc("Permission needed")
        case .screenUnreadable: return loc("Can't read the screen")
        case .agentNotReady: return loc("The agent is asking something")
        case .draftBlocks: return loc("Draft in the input box")
        case .presetInvalid: return loc("Preset needs fixing")
        case .agentRefused: return loc("The agent said no")
        case .agentUIChanged: return loc("The agent's screen changed")
        case .targetMoved: return loc("The terminal moved away")
        case .ioFailed: return loc("Couldn't reach the terminal")
        case .defaultsAtRisk: return loc("Can't protect your default")
        case .remoteHost: return loc("Runs on another computer")
        case .appBusy: return loc("Still switching")
        case .unclassified: return loc("Switch didn't finish")
        }
    }

    /// One-line summary of whether any keys left the app for this failure disposition.
    public static func dispositionLine(for disposition: SlashCommandError.Disposition) -> String {
        switch disposition {
        case .nothingSent: return loc("No keys were sent.")
        case .backedOut: return loc("Nothing was changed.")
        case .stoppedMidway: return loc("Stopped midway — check the terminal.")
        case .awaitingUser: return loc("Press Enter to confirm")
        case .nothingToDo: return loc("Nothing was changed.")
        }
    }

    /// Progress notice shown when a switch takes longer than 0.4 s.
    public static func progress(target: Target?) -> Notice {
        var lines: [String] = []
        if let target { lines.append(targetLine(target)) }
        lines.append(loc("Don't type until it finishes."))
        return Notice(title: loc("Switching…"), lines: lines, seconds: nil)
    }

    /// Notice for a successful switch, or `nil` when `successNotice` is off and there are no warnings.
    public static func make(result: SwitchResult, successNotice: Bool) -> Notice? {
        guard result.showsNotice(successNotice: successNotice) else { return nil }
        var lines = [result.warning, result.effortNote].compactMap { $0.map { "⚠️ \($0)" } }
        lines.append(targetLine(result.target))
        if let detail = result.detail { lines.append(detail) }
        if !result.slotName.isEmpty { lines.append(result.slotName) }
        let duration: TimeInterval
        if result.disposition == .switchedWithWarning {
            duration = 4
        } else {
            duration = (lines.count > 2 || result.detail != nil) ? 4 : 1.6
        }
        return Notice(title: result.summary, lines: lines, seconds: duration)
    }

    /// Notice for a failed, unchanged, or awaiting-user switch.
    public static func make(error: Error, target: Target? = nil) -> Notice {
        guard let sc = error as? SlashCommandError else {
            var lines = [dispositionLine(for: .nothingSent)]
            if let target { lines.append(targetLine(target)) }
            lines.append("\(error)")
            return Notice(title: reasonTitle(for: .ioFailed), lines: lines, seconds: 4)
        }
        switch sc.disposition {
        case .awaitingUser:
            return Notice(title: loc("Press Enter to confirm"), lines: [sc.message], seconds: 6)
        case .nothingToDo:
            return Notice(title: sc.message, lines: [], seconds: 2.5)
        case .nothingSent, .backedOut, .stoppedMidway:
            var lines = [dispositionLine(for: sc.disposition)]
            if let effectiveTarget = sc.target ?? target {
                lines.append(targetLine(effectiveTarget))
            }
            lines.append(sc.message)
            let seconds: TimeInterval
            switch sc.disposition {
            case .stoppedMidway:
                seconds = 8
            case .nothingSent, .backedOut:
                seconds = (sc.reason == .needsAccessibility || sc.reason == .needsAutomation) ? 6 : 4
            case .awaitingUser, .nothingToDo:
                seconds = 4
            }
            return Notice(title: reasonTitle(for: sc.reason), lines: lines, seconds: seconds)
        }
    }
}

/// Decides what to do when a shortcut is pressed while a switch may already be running.
public enum PressGate {
    public enum Decision: Equatable, Sendable {
        case run
        case dropSilently
        case dropWithNotice
    }

    public static func decide(busy: Bool, awaitingConfirmation: Bool) -> Decision {
        guard busy else { return .run }
        return awaitingConfirmation ? .dropSilently : .dropWithNotice
    }
}

/// Ensures System Settings is opened automatically at most once per permission kind per launch.
public struct PermissionPromptGate: Sendable {
    public enum Kind: Hashable, Sendable {
        case accessibility
        case automation
    }

    private var opened: Set<Kind> = []

    public init() {}

    /// Returns `true` the first time `kind` is requested during this launch, and `false` thereafter.
    public mutating func shouldAutoOpen(_ kind: Kind) -> Bool {
        opened.insert(kind).inserted
    }
}

/// Compact summary of the last switch attempt, shown as one line under the menu header.
public struct LastSwitchRecord: Equatable, Sendable {
    public let at: Date
    public let summary: String

    public init(at: Date = Date(), summary: String) {
        self.at = at
        self.summary = summary
    }

    public static func switched(_ result: SwitchResult, at: Date = Date()) -> LastSwitchRecord {
        LastSwitchRecord(at: at, summary: result.summary)
    }

    public static func failed(_ error: Error, at: Date = Date()) -> LastSwitchRecord {
        if let sc = error as? SlashCommandError {
            if sc.disposition == .nothingToDo {
                return LastSwitchRecord(at: at, summary: sc.message)
            }
            let disp = Notice.dispositionLine(for: sc.disposition)
            let title = Notice.reasonTitle(for: sc.reason)
            return LastSwitchRecord(at: at, summary: "\(disp) — \(title)")
        }
        return LastSwitchRecord(at: at, summary: "\(Notice.dispositionLine(for: .nothingSent)) — \(Notice.reasonTitle(for: .ioFailed))")
    }

    /// Formats `"12s ago: No keys were sent. — The agent is asking something"` (localized).
    public func menuLine(now: Date = Date()) -> String {
        let elapsed = max(0, Int(now.timeIntervalSince(at)))
        let age: String
        if elapsed < 60 {
            age = loc("%@s ago", elapsed)
        } else if elapsed < 3600 {
            age = loc("%@m ago", elapsed / 60)
        } else {
            age = loc("%@h ago", elapsed / 3600)
        }
        return loc("%@: %@", age, summary)
    }
}
