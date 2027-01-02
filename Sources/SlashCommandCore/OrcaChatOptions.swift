import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Interprets Orca's structured chat options and prepares option changes.
public enum OrcaChatOptions {
    public struct Effort: Equatable, Sendable {
        public let value: String
        public let label: String

        public init(value: String, label: String) {
            self.value = value
            self.label = label
        }
    }

    public struct Model: Equatable, Sendable {
        public let id: String
        public let label: String
        public let efforts: [Effort]

        public init(id: String, label: String, efforts: [Effort]) {
            self.id = id
            self.label = label
            self.efforts = efforts
        }
    }

    public struct Options: Equatable, Sendable {
        public let models: [Model]
        public let current: [String: String]
        public let acceptedSources: [String: String]
        /// Option keys Orca reports as currently using their default (`current.defaulted`).
        public let defaulted: Set<String>

        public init(models: [Model], current: [String: String], acceptedSources: [String: String], defaulted: Set<String> = []) {
            self.models = models
            self.current = current
            self.acceptedSources = acceptedSources
            self.defaulted = defaulted
        }

        public var currentModel: String? { current["model"] }
        public var currentEffort: String? { current["effort"] }

        public func holds(key: String, value: String) -> Bool {
            current[key] == value && acceptedSources[key] == "saved"
        }

        /// True when Orca reports `value` for `key` either as saved or as its active default.
        /// Used before stepping effort so a fresh chat running on Orca's default model/effort can step
        /// without requiring a manual dropdown click first; write verification still requires `holds` (`"saved"`).
        public func knows(key: String, value: String) -> Bool {
            guard current[key] == value else { return false }
            if acceptedSources[key] == "saved" || acceptedSources[key] == "default" { return true }
            return defaulted.contains(key)
        }

        /// Model IDs take precedence over display labels.
        public func model(for wanted: String) -> Match {
            let name = OrcaView.normalized(wanted)
            let ids = models.filter { OrcaView.normalized($0.id) == name }
            if let match = ids.first {
                return ids.count == 1 ? .found(match) : .ambiguous
            }
            let labels = models.filter { OrcaView.normalized($0.label) == name }
            if let match = labels.first {
                return labels.count == 1 ? .found(match) : .ambiguous
            }
            let compact = String(name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
            if let alias = AgyScreen.renamedModelAliases[compact] {
                let aliased = models.filter {
                    String(OrcaView.normalized($0.label).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) == alias
                }
                if let match = aliased.first {
                    return aliased.count == 1 ? .found(match) : .ambiguous
                }
            }
            return .missing
        }
    }

    public enum Match: Equatable, Sendable {
        case found(Model), missing, ambiguous
    }

    /// Reads the result of agentSession.options.
    public static func parse(_ result: [String: Any]) -> Options? {
        guard let listed = result["models"] as? [[String: Any]],
              let current = result["current"] as? [String: Any] else { return nil }
        var models: [Model] = []
        for model in listed {
            guard let id = model["id"] as? String, !id.isEmpty else { return nil }
            let label = model["label"] as? String ?? ""
            var efforts: [Effort] = []
            if let rawEfforts = model["efforts"], !(rawEfforts is NSNull) {
                guard let listedEfforts = rawEfforts as? [[String: Any]] else { return nil }
                for effort in listedEfforts {
                    guard let value = effort["value"] as? String, !value.isEmpty,
                          let label = effort["label"] as? String, !label.isEmpty else { return nil }
                    efforts.append(Effort(value: value, label: label))
                }
            }
            models.append(Model(id: id, label: label.isEmpty ? id : label, efforts: efforts))
        }
        var selected: [String: String] = [:]
        for key in ["model", "effort"] {
            guard let value = current[key], !(value is NSNull) else { continue }
            guard let text = value as? String else { return nil }
            if !text.isEmpty { selected[key] = text }
        }
        guard let sources = (current["acceptedInputSources"] ?? [:]) as? [String: Any] else { return nil }
        let defaulted = Set((current["defaulted"] as? [Any] ?? []).compactMap { $0 as? String })
        return Options(models: models, current: selected, acceptedSources: sources.compactMapValues { $0 as? String }, defaulted: defaulted)
    }

    /// Effort values take precedence over display labels.
    public static func effort(_ wanted: String, in model: Model) -> String? {
        let name = OrcaView.normalized(wanted)
        let values = model.efforts.filter { OrcaView.normalized($0.value) == name }
        if !values.isEmpty { return values.count == 1 ? values.first?.value : nil }
        let labels = model.efforts.filter { OrcaView.normalized($0.label) == name }
        if !labels.isEmpty { return labels.count == 1 ? labels.first?.value : nil }
        func aliasKey(_ text: String) -> String {
            let compact = OrcaView.normalized(text).replacingOccurrences(of: " ", with: "")
            return compact == "extrahigh" ? "xhigh" : compact
        }
        let alias = aliasKey(wanted)
        let aliased = model.efforts.filter { aliasKey($0.value) == alias || aliasKey($0.label) == alias }
        return aliased.count == 1 ? aliased.first?.value : nil
    }

    /// Steps through the reported efforts from lower to higher, without wrapping.
    /// Known effort strengths are ordered weakest-first (matching Orca's native slider, since providers such as
    /// Grok report efforts highest-first), and an explicit `default` entry is placed at the lowest stop so raising
    /// from the top level stops instead of stepping into `default`.
    public static func neighbor(of current: String, up: Bool, in model: Model) -> String? {
        let ordered = orderedEfforts(in: model)
        guard let index = ordered.firstIndex(where: { $0.value == current }) else { return nil }
        let next = index + (up ? 1 : -1)
        return ordered.indices.contains(next) ? ordered[next].value : nil
    }

    static func isDefaultEffort(_ value: String) -> Bool {
        OrcaView.normalized(value) == "default"
    }

    private static let effortRanks: [String: Int] = [
        "none": 0, "off": 0,
        "minimal": 1,
        "low": 2,
        "medium": 3,
        "high": 4,
        "xhigh": 5, "extrahigh": 5,
        "max": 6,
        "ultra": 7,
    ]

    private static func effortRank(_ value: String) -> Int? {
        let compact = OrcaView.normalized(value).replacingOccurrences(of: " ", with: "")
        return effortRanks[compact]
    }

    static func orderedEfforts(in model: Model) -> [Effort] {
        let defaults = model.efforts.filter { isDefaultEffort($0.value) }
        let levels = model.efforts.filter { !isDefaultEffort($0.value) }
        let ranked = levels.enumerated()
            .compactMap { entry -> (offset: Int, rank: Int, effort: Effort)? in
                guard let rank = effortRank(entry.element.value) else { return nil }
                return (entry.offset, rank, entry.element)
            }
            .sorted { $0.rank != $1.rank ? $0.rank < $1.rank : $0.offset < $1.offset }
            .map(\.effort)
        var next = 0
        let orderedLevels = levels.map { choice -> Effort in
            guard effortRank(choice.value) != nil else { return choice }
            defer { next += 1 }
            return ranked[next]
        }
        return defaults + orderedLevels
    }

    public static func operationID(now: Date, entropy: UUID) -> String {
        let milliseconds = Int64((now.timeIntervalSince1970 * 1000).rounded(.down))
        let hex = entropy.uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        return String(format: "%013lld", milliseconds) + "-" + hex
    }

    public static func accepted(_ setOptionResult: [String: Any]) -> Bool {
        setOptionResult["ok"] as? Bool == true
    }

    /// Hashes the canonical JSON for agentSession.setOption. An empty result means hashing is unavailable.
    public static func fingerprint(sessionID: String, key: String, value: String) -> String {
        #if canImport(CryptoKit)
        let json = """
        {"fields":{"key":\(quoted(key)),"value":\(quoted(value))},"method":"agentSession.setOption","sessionId":\(quoted(sessionID))}
        """
        return SHA256.hash(data: Data(json.utf8)).map { String(format: "%02x", $0) }.joined()
        #else
        return ""
        #endif
    }

    /// Builds the parameters for agentSession.setOption.
    public static func setOptionParams(sessionID: String, key: String, value: String, operationID: String) -> [String: Any] {
        let envelope: [String: Any] = [
            "sessionId": sessionID,
            "clientOperationId": operationID,
            "expectedRuntimeFence": NSNull(),
            "payloadFingerprint": fingerprint(sessionID: sessionID, key: key, value: value),
        ]
        return ["envelope": envelope, "key": key, "value": value]
    }

    #if canImport(CryptoKit)
    /// Quotes a string with the same escaping as JavaScript's JSON.stringify.
    private static func quoted(_ string: String) -> String {
        var result = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\u{08}": result += "\\b"
            case "\u{0c}": result += "\\f"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case "\u{00}"..."\u{1f}": result += String(format: "\\u%04x", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        result += "\""
        return result
    }
    #endif
}
