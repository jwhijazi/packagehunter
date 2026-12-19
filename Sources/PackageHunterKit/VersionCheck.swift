import Foundation

/// A semantic version, compared numerically. A leading `v` is ignored,
/// missing components read as 0, and a release outranks its
/// prereleases (`2.0.0` > `2.0.0-beta`).
public struct Semver: Comparable, Sendable, Equatable {
    public var major: Int
    public var minor: Int
    public var patch: Int
    public var prerelease: String?

    public init?(string: String) {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        guard !text.isEmpty else { return nil }
        let coreAndPre = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = coreAndPre[0].split(separator: ".").compactMap { Int($0) }
        guard !core.isEmpty, core.count <= 3 else { return nil }
        major = core[0]
        minor = core.count > 1 ? core[1] : 0
        patch = core.count > 2 ? core[2] : 0
        prerelease = coreAndPre.count > 1 ? String(coreAndPre[1]) : nil
    }

    public static func < (lhs: Semver, rhs: Semver) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        switch (lhs.prerelease, rhs.prerelease) {
        case (.none, .none): return false
        case (.none, .some): return false // release > prerelease
        case (.some, .none): return true
        case let (.some(a), .some(b)):
            let partsA = a.split(separator: ".")
            let partsB = b.split(separator: ".")
            for index in 0..<min(partsA.count, partsB.count) {
                if partsA[index] == partsB[index] { continue }
                if let intA = Int(partsA[index]), let intB = Int(partsB[index]) {
                    return intA < intB
                }
                return String(partsA[index]) < String(partsB[index])
            }
            return partsA.count < partsB.count
        }
    }
}

/// How far an available update reaches (S-056): the first
/// component that differs between the installed and latest
/// version. Nil when latest is not newer or either side does
/// not parse.
public enum VersionBump: String, Sendable {
    case major = "Major"
    case minor = "Minor"
    case patch = "Patch"

    public static func between(installed: String, latest: String) -> VersionBump? {
        guard let from = Semver(string: installed), let to = Semver(string: latest), to > from else { return nil }
        if to.major != from.major { return .major }
        if to.minor != from.minor { return .minor }
        return .patch
    }
}

public enum VersionCheckError: Error, Equatable, Sendable {
    case httpStatus(Int)
    case invalidResponse
    case offline
}

/// The seam between the checker and a registry. Production fetches over
/// the network; tests inject a fixture fetcher.
public protocol RegistryFetching: Sendable {
    func registryData(package: String) async throws -> Data
}

/// Fetches npm registry documents (`registry.npmjs.org/<package>`).
public struct URLSessionRegistryFetcher: RegistryFetching {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func registryData(package: String) async throws -> Data {
        let escaped = package.replacingOccurrences(of: "/", with: "%2F")
        guard let url = URL(string: "https://registry.npmjs.org/\(escaped)") else {
            throw VersionCheckError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw VersionCheckError.invalidResponse
            }
            guard http.statusCode == 200 else {
                throw VersionCheckError.httpStatus(http.statusCode)
            }
            return data
        } catch let error as VersionCheckError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw VersionCheckError.offline
        }
    }
}

/// Reads the latest stable version out of a registry document:
/// `dist-tags.latest` when present, otherwise the highest non-prerelease
/// version in the document.
public enum LatestVersionParser {
    private struct RegistryDocument: Decodable {
        var distTags: [String: String]?
        var versions: [String: Empty]?

        enum CodingKeys: String, CodingKey {
            case distTags = "dist-tags"
            case versions
        }
    }

    private struct Empty: Decodable {}

    public static func latestStable(from data: Data) -> String? {
        // crates.io documents carry crate.max_stable_version (S-060).
        if let object = try? JSONSerialization.jsonObject(with: data),
           let document = object as? [String: Any],
           let crate = document["crate"] as? [String: Any],
           let stable = crate["max_stable_version"] as? String, !stable.isEmpty {
            return stable
        }
        // PyPI documents carry info.version (S-061).
        if let object = try? JSONSerialization.jsonObject(with: data),
           let document = object as? [String: Any],
           let info = document["info"] as? [String: Any],
           let version = info["version"] as? String, !version.isEmpty {
            return version
        }
        guard let document = try? JSONDecoder().decode(RegistryDocument.self, from: data) else { return nil }
        if let latest = document.distTags?["latest"], !latest.isEmpty {
            return latest
        }
        let allVersions = document.versions.map { Array($0.keys) } ?? []
        let stable = allVersions.filter { version in
            Semver(string: version) != nil && !version.contains("-")
        }
        return stable.max { Semver(string: $0)! < Semver(string: $1)! }
    }
}

/// Fetches crates.io documents (`crates.io/api/v1/crates/<name>`,
/// S-060). crates.io requires a descriptive User-Agent.
public struct CratesIoRegistryFetcher: RegistryFetching {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func registryData(package: String) async throws -> Data {
        let escaped = package.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? package
        guard let url = URL(string: "https://crates.io/api/v1/crates/\(escaped)") else {
            throw VersionCheckError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.setValue("PackageHunter/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw VersionCheckError.invalidResponse }
        guard http.statusCode == 200 else { throw VersionCheckError.httpStatus(http.statusCode) }
        return data
    }
}

/// Fetches PyPI documents (`pypi.org/pypi/<name>/json`, S-061).
public struct PyPIRegistryFetcher: RegistryFetching {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func registryData(package: String) async throws -> Data {
        let escaped = package.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? package
        guard let url = URL(string: "https://pypi.org/pypi/\(escaped)/json") else {
            throw VersionCheckError.invalidResponse
        }
        let (data, response) = try await session.data(for: URLRequest(url: url))
        guard let http = response as? HTTPURLResponse else { throw VersionCheckError.invalidResponse }
        guard http.statusCode == 200 else { throw VersionCheckError.httpStatus(http.statusCode) }
        return data
    }
}

/// Asks registries for latest versions, caching each answer for an hour.
/// The clock is injected so tests control staleness.
public actor VersionChecker {
    public static let cacheLifetime: TimeInterval = 3_600

    private let fetcher: any RegistryFetching
    private let now: () -> Date
    private var cache: [String: (version: String, at: Date)] = [:]

    public init(fetcher: any RegistryFetching, now: @escaping () -> Date = { Date.now }) {
        self.fetcher = fetcher
        self.now = now
    }

    public func latestVersion(for package: String, force: Bool = false) async throws -> String {
        if !force, let cached = cache[package], now().timeIntervalSince(cached.at) < Self.cacheLifetime {
            return cached.version
        }
        let data = try await fetcher.registryData(package: package)
        guard let latest = LatestVersionParser.latestStable(from: data) else {
            throw VersionCheckError.invalidResponse
        }
        cache[package] = (latest, now())
        return latest
    }

    public func isUpdateAvailable(installed: String, latest: String) -> Bool {
        guard let installedVersion = Semver(string: installed), installed != "—",
              let latestVersion = Semver(string: latest) else { return false }
        return latestVersion > installedVersion
    }
}
