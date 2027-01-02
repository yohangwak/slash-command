import Foundation

/// claude's `/model` and `/effort` change not only this session but also the "new session defaults" (`~/.claude/settings.json`).
/// The content before the switch is captured and, after the switch, only the defaults are put back. Sessions already open do not re-read the file, so they are unaffected.
public struct ClaudeDefaults: Sendable {
    public let url: URL

    public init(url: URL = ClaudeDefaults.defaultURL) {
        self.url = url.resolvingSymlinksInPath()
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    }

    public enum Outcome: Equatable, Sendable {
        case unchanged
        case restored
        case failed(String)
    }

    /// The file's modification time (microseconds). claude rewrites this file on every `/model` and `/effort` even if the value is the same (measured on 2.1.289).
    public func stamp() -> Int64? {
        guard let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return nil }
        return Int64(date.timeIntervalSince1970 * 1_000_000)
    }

    public func snapshot() -> DefaultsSnapshot {
        DefaultsFile.snapshot(url)
    }

    public func restore(to snapshot: DefaultsSnapshot) -> Outcome {
        let original: Data
        switch snapshot {
        case .unreadable(let reason):
            return .failed(loc("Could not read the %@ settings file before switching: %@", "claude", reason))
        case .absent:
            if let outcome = removeCreatedFile() { return outcome }
            // Other settings are in the file now too, so it was not only this switch that wrote it. Compare with an empty file: the usual
            // rules then report that the default cannot be put back automatically, and nothing is removed.
            original = Data("{}".utf8)
        case .content(let data):
            original = data
        }
        guard let current = try? Data(contentsOf: url) else {
            return .failed(loc("Could not read the settings file"))
        }
        switch ClaudeDefaults.restoredContents(original: original, current: current) {
        case .unchanged:
            return .unchanged
        case .failed(let reason):
            return .failed(reason)
        case .write(let data):
            do {
                let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
                try data.write(to: url, options: .atomic)
                if let permissions {
                    try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
                }
                return .restored
            } catch {
                return .failed(error.localizedDescription)
            }
        }
    }

    /// The file did not exist before the switch, so claude created it. Removes it only when nothing but the default keys is in it;
    /// returns nil when other settings are in it too (another session may have written them), and those must stay.
    private func removeCreatedFile() -> Outcome? {
        guard FileManager.default.fileExists(atPath: url.path) else { return .unchanged }
        guard let current = try? Data(contentsOf: url) else {
            return .failed(loc("Could not read the settings file"))
        }
        guard let json = ClaudeDefaults.object(current) else {
            return .failed(loc("The settings file is not a JSON object"))
        }
        if ClaudeDefaults.stripped(json).count > 0 { return nil }
        var file = url
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil {
            // The link pointed at a file that did not exist yet (a dotfiles setup, say). Claude created that file, so it is the file
            // that goes, never the user's link.
            file = url.resolvingSymlinksInPath()
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) == nil else {
                return .failed(loc("Could not read the settings file"))
            }
        }
        do {
            try FileManager.default.removeItem(at: file)
            return .restored
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Pure logic

    enum Decision: Equatable {
        case unchanged
        case write(Data)
        case failed(String)
    }

    /// Builds the file content with only the default keys (model · effortLevel · modelSettings.*.effortLevel) restored.
    static func restoredContents(original: Data, current: Data) -> Decision {
        guard let before = object(original), let after = object(current) else {
            return .failed(loc("The settings file is not a JSON object"))
        }
        if tracked(before) == tracked(after) { return .unchanged }
        // If nothing but the default keys changed, put back the original bytes unchanged (preserves formatting and key order).
        if DefaultsFile.jsonEqual(stripped(before), stripped(after)) { return .write(original) }

        // Other settings changed in the meantime too: fix only the default lines in the current file.
        guard var text = String(data: current, encoding: .utf8) else {
            return .failed(loc("The settings file is not UTF-8"))
        }
        let old = tracked(before)
        for (key, value) in tracked(after) where old[key] != value {
            guard let wanted = old[key] else {
                return .failed(loc("A default (%@) that was not there before the switch appeared, so it could not be put back automatically", key))
            }
            guard let patched = replacingValue(in: text, key: key, with: wanted) else {
                return .failed(loc("Could not find where the default (%@) is", key))
            }
            text = patched
        }
        let data = Data(text.utf8)
        guard let result = object(data), tracked(result) == old, DefaultsFile.jsonEqual(stripped(result), stripped(after)) else {
            return .failed(loc("The corrected defaults did not come out as expected, so they were not written"))
        }
        return .write(data)
    }

    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The default keys and values. Keys are "model" · "effortLevel" · "modelSettings.<model>.effortLevel".
    static func tracked(_ json: [String: Any]) -> [String: String] {
        var out: [String: String] = [:]
        if let model = json["model"] as? String { out["model"] = model }
        if let effort = json["effortLevel"] as? String { out["effortLevel"] = effort }
        if let settings = json["modelSettings"] as? [String: Any] {
            for (id, value) in settings {
                if let effort = (value as? [String: Any])?["effortLevel"] as? String {
                    out["modelSettings.\(id).effortLevel"] = effort
                }
            }
        }
        return out
    }

    static func stripped(_ json: [String: Any]) -> [String: Any] {
        var copy = json
        copy["model"] = nil
        copy["effortLevel"] = nil
        if var settings = copy["modelSettings"] as? [String: Any] {
            for (id, value) in settings {
                guard var entry = value as? [String: Any] else { continue }
                entry["effortLevel"] = nil
                settings[id] = entry.isEmpty ? nil : entry
            }
            copy["modelSettings"] = settings.isEmpty ? nil : settings
        }
        return copy
    }

    /// In the 2-space-indented JSON claude writes, changes only the string value of that key. Edits only when there is exactly one match.
    static func replacingValue(in text: String, key: String, with value: String) -> String? {
        let pattern: String
        let parts = key.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 1 {
            pattern = "(?m)^(  \"\(NSRegularExpression.escapedPattern(for: key))\": \")(?:[^\"\\\\]|\\\\.)*(\")"
        } else if parts.count >= 3, parts.first == "modelSettings", parts.last == "effortLevel" {
            let id = parts[1..<(parts.count - 1)].joined(separator: ".")
            pattern = "(\"\(NSRegularExpression.escapedPattern(for: id))\": \\{\\s*\"effortLevel\": \")(?:[^\"\\\\]|\\\\.)*(\")"
        } else {
            return nil
        }
        guard let encodedValue = jsonStringContent(value),
              let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard regex.numberOfMatches(in: text, range: range) == 1 else { return nil }
        let template = "$1" + NSRegularExpression.escapedTemplate(for: encodedValue) + "$2"
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }

    private static func jsonStringContent(_ value: String) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: [.withoutEscapingSlashes]),
              let array = String(data: data, encoding: .utf8),
              array.count >= 4, array.hasPrefix("[\""), array.hasSuffix("\"]") else { return nil }
        return String(array.dropFirst(2).dropLast(2))
    }
}
