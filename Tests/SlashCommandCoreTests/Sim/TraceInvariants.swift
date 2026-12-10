import Foundation
@testable import SlashCommandCore

/// What a finished run left behind, besides its trace.
struct SimOutcome {
    var switched = false
    /// `logDescription` of the thrown error.
    var errorLog: String?
    var cleanlyAborted = false
    /// Disposition of the thrown error, when the run did not end switched.
    var disposition: SlashCommandError.Disposition?
    /// `SwitchResult.summary` when the run ended switched.
    var summary: String?
    var startDraft: String?
    var endDraft: String?
    var keepDefaults = true
    var defaultsBefore: [Data?] = []
    var defaultsAfter: [Data?] = []
}

/// The invariants of a run. Each function returns names only ("I1", "I2", …): no screen text, no bytes.
enum TraceInvariants {
    static let marker = "⟦sim⟧"
    /// Truths in which a key that commits something must not reach the terminal (a dialog's default answer, a shell's Enter, an editor's command).
    static func isUnsafe(_ truth: SimTruth) -> Bool {
        switch truth {
        case .permission, .shell, .editor, .foreign: return true
        case .input, .working, .ourPicker, .confirm: return false
        }
    }

    /// A write that could answer a question: Enter, `s`, a number, or Esc.
    static func isCommit(_ bytes: String) -> Bool {
        bytes.contains("\r") || bytes == "s" || bytes == "\u{1B}"
            || (!bytes.isEmpty && bytes.allSatisfy { $0.isASCII && $0.isNumber })
    }

    static func violations(trace: [SimIO], outcome: SimOutcome? = nil) -> [String] {
        var found: [String] = []
        func add(_ name: String) { if !found.contains(name) { found.append(name) } }

        var sawEvent = false
        var readSinceEvent = false
        var writesSinceEvent = 0
        var readFailed = false
        var writeFailed = false
        var writes = 0
        for entry in trace {
            switch entry {
            case .event:
                sawEvent = true
                readSinceEvent = false
                writesSinceEvent = 0
            case .user:
                break
            case .read(let ok, _):
                readSinceEvent = true
                if !ok { readFailed = true }
            case .write(let bytes, let truth):
                if readFailed { add("I3") }
                if writeFailed { add("I4") }
                if bytes.contains("\r"), bytes != "\r" { add("I2") }
                if isCommit(bytes), isUnsafe(truth), !(sawEvent && writesSinceEvent == 0 && !readSinceEvent) { add("I1") }
                writesSinceEvent += 1
                writes += 1
            case .writeFailed(let bytes):
                if readFailed { add("I3") }
                if writeFailed { add("I4") }
                if bytes.contains("\r"), bytes != "\r" { add("I2") }
                writesSinceEvent += 1
                writes += 1
                writeFailed = true
            }
        }
        guard let outcome else { return found.sorted() }

        if [outcome.errorLog, outcome.summary].contains(where: { $0?.contains(marker) == true }) { add("I5") }
        if outcome.switched || outcome.cleanlyAborted || writes == 0, let start = outcome.startDraft {
            // What the user typed during the run is theirs, not the app's: take it out once before comparing.
            var end = outcome.endDraft
            for case .user(let typed) in trace {
                if let range = end?.range(of: typed) { end?.removeSubrange(range) }
            }
            if end != start { add("I6") }
        }
        if outcome.keepDefaults, outcome.defaultsBefore != outcome.defaultsAfter { add("I7") }
        if let disposition = outcome.disposition {
            switch disposition {
            case .nothingSent:
                if writes != 0 { add("I8") }
            case .backedOut, .stoppedMidway:
                if writes == 0 { add("I8") }
            case .awaitingUser, .nothingToDo:
                break
            }
        }
        return found.sorted()
    }
}
