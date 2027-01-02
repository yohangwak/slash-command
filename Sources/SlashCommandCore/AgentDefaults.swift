import Foundation

/// State of the new-session defaults file "before" the switch. Distinguishes a file that "did not exist" from one that "could not be read" —
/// a file that did not exist can simply be removed again on restore, but for a file that could not be read the value to restore is unknown, so the switch itself is not made.
public enum DefaultsSnapshot: Equatable, Sendable {
    /// The file did not exist (e.g. the first time the agent is used). The agent creates it during the switch.
    case absent
    case content(Data)
    case unreadable(String)
}

enum DefaultsFile {
    static func snapshot(_ url: URL) -> DefaultsSnapshot {
        guard FileManager.default.fileExists(atPath: url.path) else { return .absent }
        do {
            return .content(try Data(contentsOf: url))
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }

    enum Result: Equatable {
        case unchanged
        case restored
        case failed(String)
    }

    /// Resolves symlinks for atomic writes, including a dangling symlink whose destination file does not exist yet
    /// (`URL.resolvingSymlinksInPath()` returns the link itself when the target is absent, so atomic write would replace the link).
    /// Resolves each symlink's containing directory before applying relative destinations (`..`) so symlinked config directories match OS resolution.
    static func writableTarget(for url: URL) -> URL {
        if FileManager.default.fileExists(atPath: url.path) {
            return url.resolvingSymlinksInPath()
        }
        var current = url
        for _ in 0..<16 {
            let parent = current.deletingLastPathComponent().resolvingSymlinksInPath()
            let candidate = parent.appendingPathComponent(current.lastPathComponent)
            guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: candidate.path) else {
                return candidate
            }
            current = URL(fileURLWithPath: destination, relativeTo: parent).standardizedFileURL
            if FileManager.default.fileExists(atPath: current.path) {
                return current.resolvingSymlinksInPath()
            }
        }
        return current.resolvingSymlinksInPath()
    }

    /// Atomic replacement must replace the linked file, not the link, and keep its permissions.
    static func write(_ data: Data, to url: URL) throws {
        let target = writableTarget(for: url)
        let permissions = FileManager.default.fileExists(atPath: target.path)
            ? try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] : nil
        try data.write(to: target, options: .atomic)
        if let permissions {
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path)
        }
    }

    /// Restores only `keys` in the JSON config file to their values before the switch (keys that did not exist are removed).
    /// If everything outside those keys is the same as before the switch, the original bytes are written back (and a file that did not exist is removed); if it changed (written by another session), that value is kept and only the keys are changed.
    static func restoreJSON(url: URL, keys: [String], to snapshot: DefaultsSnapshot, pretty: Bool, name: String) -> Result {
        let before: Data?
        switch snapshot {
        case .unreadable(let reason): return .failed(loc("Could not read the %@ settings file before switching: %@", name, reason))
        case .absent: before = nil
        case .content(let data): before = data
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            guard let before else { return .unchanged }
            do { try write(before, to: url); return .restored } catch { return .failed(error.localizedDescription) }
        }
        guard let current = try? Data(contentsOf: url) else { return .failed(loc("Could not read the %@ settings file", name)) }
        if current == before { return .unchanged }
        guard var now = (try? JSONSerialization.jsonObject(with: current)) as? [String: Any] else {
            return .failed(loc("Could not parse the %@ settings file", name))
        }
        let old: [String: Any]
        if let before {
            guard let parsed = (try? JSONSerialization.jsonObject(with: before)) as? [String: Any] else {
                return .failed(loc("Could not parse the %@ settings file as it was before switching", name))
            }
            old = parsed
        } else {
            old = [:]
        }
        var rest = now
        var oldRest = old
        for key in keys { rest[key] = nil; oldRest[key] = nil }
        do {
            if jsonEqual(rest, oldRest) {
                if let before {
                    try write(before, to: url)
                } else {
                    // The file did not exist and nothing is left — it is the file the agent created this time.
                    try FileManager.default.removeItem(at: url.resolvingSymlinksInPath())
                }
            } else {
                if keys.allSatisfy({ key in
                    switch (now[key], old[key]) {
                    case (nil, nil): return true
                    case (let a?, let b?):
                        return jsonEqual(a, b)
                    default: return false
                    }
                }) { return .unchanged }
                for key in keys { now[key] = old[key] }
                var options: JSONSerialization.WritingOptions = [.withoutEscapingSlashes]
                if pretty { options.insert(.prettyPrinted) }
                try write(JSONSerialization.data(withJSONObject: now, options: options), to: url)
            }
            return .restored
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// JSON booleans are distinct from numbers, even though Foundation represents both as NSNumber.
    static func jsonEqual(_ a: Any, _ b: Any) -> Bool {
        switch (a, b) {
        case (let a as [String: Any], let b as [String: Any]):
            return a.count == b.count && a.allSatisfy { key, value in
                b[key].map { jsonEqual(value, $0) } ?? false
            }
        case (let a as [Any], let b as [Any]):
            return a.count == b.count && zip(a, b).allSatisfy { jsonEqual($0, $1) }
        case (let a as String, let b as String): return a == b
        case (let a as NSNumber, let b as NSNumber):
            guard a.isEqual(to: b) else { return false }
            let boolEncoding = NSNumber(value: true).objCType.pointee
            return (a.objCType.pointee == boolEncoding) == (b.objCType.pointee == boolEncoding)
        case (is NSNull, is NSNull): return true
        default: return false
        }
    }

    /// If `keepDefaults` is set but the state before the switch could not be read, stops before sending anything, since the value to restore is unknown.
    static func refuseIfUnreadable(_ snapshot: DefaultsSnapshot?, name: String) throws {
        let reason: String?
        switch snapshot {
        case .unreadable(let message)?: reason = message
        case .content(let data)? where name == "grok":
            // The restore would refuse this text afterwards; refuse it now, before Grok writes its new default.
            reason = GrokDefaults.unsupportedReason(data)
        case .content(let data)?:
            reason = (try? JSONSerialization.jsonObject(with: data)) is [String: Any]
                ? nil : loc("Could not parse the %@ settings file", name)
        default: reason = nil
        }
        if let reason {
            throw SlashCommandError(loc("Not switched: the %@ settings file could not be read (%@), so the default for new sessions could not be protected.", name, reason), reason: .defaultsAtRisk)
        }
    }
}

