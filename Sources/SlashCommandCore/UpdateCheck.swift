import Foundation

/// Manual check for a newer Slash Command release on GitHub.
///
/// Runs only when the user clicks "Check for Updates…" — never automatically on launch or in the background.
/// Sends no personal data, presets, or screen text: only a plain GET to the public GitHub latest-release endpoint.
public enum UpdateCheck {
    public static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/yohangwak/slash-command/releases/latest")!

    public struct Version: Equatable, Comparable, Sendable {
        public let major: Int
        public let minor: Int
        public let patch: Int

        public init?(_ raw: String) {
            var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("v") || text.hasPrefix("V") {
                text.removeFirst()
            }
            guard !text.isEmpty, !text.contains("-"), !text.contains("+") else { return nil }
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 2 || parts.count == 3 else { return nil }
            var numbers: [Int] = []
            for part in parts {
                guard !part.isEmpty, part.allSatisfy(\.isNumber), let value = Int(part) else { return nil }
                numbers.append(value)
            }
            self.major = numbers[0]
            self.minor = numbers[1]
            self.patch = numbers.count == 3 ? numbers[2] : 0
        }

        public var string: String { "\(major).\(minor).\(patch)" }

        public static func < (lhs: Version, rhs: Version) -> Bool {
            if lhs.major != rhs.major { return lhs.major < rhs.major }
            if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
            return lhs.patch < rhs.patch
        }
    }

    public struct Release: Equatable, Sendable {
        public let version: String
        public let url: URL

        public init(version: String, url: URL) {
            self.version = version
            self.url = url
        }
    }

    public enum Status: Equatable, Sendable {
        case upToDate(current: String)
        case updateAvailable(current: String, latest: Release)
        case failed(String)
    }

    private struct GitHubRelease: Decodable {
        let tagName: String
        let htmlURL: String?
        let draft: Bool?
        let prerelease: Bool?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case draft
            case prerelease
        }
    }

    /// Accepts only GitHub release URLs belonging to this repository; anything else falls back to `ProjectLinks.releases`.
    public static func validatedReleaseURL(_ raw: String?) -> URL {
        guard let raw,
              let components = URLComponents(string: raw),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == "github.com",
              components.user == nil,
              components.password == nil,
              components.port == nil,
              let url = components.url else {
            return ProjectLinks.releases
        }
        let path = components.path
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        guard path.hasPrefix("/yohangwak/slash-command/releases/"),
              !segments.contains(".."),
              !segments.contains(".") else {
            return ProjectLinks.releases
        }
        return url
    }

    public static func parse(data: Data, currentVersion: String = ProjectLinks.appVersion) -> Status {
        guard let current = Version(currentVersion) else {
            return .failed(loc("Could not read the latest release information."))
        }
        guard let decoded = try? JSONDecoder().decode(GitHubRelease.self, from: data),
              decoded.draft != true,
              decoded.prerelease != true,
              let latest = Version(decoded.tagName) else {
            return .failed(loc("Could not read the latest release information."))
        }
        if latest > current {
            let release = Release(version: latest.string, url: validatedReleaseURL(decoded.htmlURL))
            return .updateAvailable(current: current.string, latest: release)
        }
        return .upToDate(current: current.string)
    }

    #if !os(Windows)
    /// Fetches the latest GitHub release asynchronously on an ephemeral session (no cookies, no cache).
    public static func fetchLatest(currentVersion: String = ProjectLinks.appVersion,
                                   timeout: TimeInterval = 10,
                                   completion: @escaping (Status) -> Void) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        var request = URLRequest(url: latestReleaseAPIURL)
        request.httpMethod = "GET"
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SlashCommand/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let task = session.dataTask(with: request) { data, response, error in
            defer { session.finishTasksAndInvalidate() }
            if let error {
                completion(.failed(error.localizedDescription))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completion(.failed(loc("Could not read the latest release information.")))
                return
            }
            guard http.statusCode == 200, let data else {
                completion(.failed(loc("GitHub returned HTTP %@.", String(http.statusCode))))
                return
            }
            completion(parse(data: data, currentVersion: currentVersion))
        }
        task.resume()
    }
    #endif
}
