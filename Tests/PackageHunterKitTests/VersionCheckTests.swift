import Foundation
@testable import PackageHunterKit
import Testing

actor CountingFetcher: RegistryFetching {
    private(set) var calls = 0
    var response: Result<Data, VersionCheckError>

    init(response: Result<Data, VersionCheckError>) {
        self.response = response
    }

    func registryData(package: String) async throws -> Data {
        calls += 1
        switch response {
        case .success(let data): return data
        case .failure(let error): throw error
        }
    }
}

@Test("Parser prefers dist-tags.latest over any prerelease")
func parserDistTags() {
    let json = #"{"dist-tags":{"latest":"2.0.0","beta":"3.0.0-beta"},"versions":{"2.0.0":{},"3.0.0-beta":{}}}"#
    #expect(LatestVersionParser.latestStable(from: Data(json.utf8)) == "2.0.0")
}

@Test("Parser falls back to the highest stable version, compared numerically")
func parserFallback() {
    let json = #"{"versions":{"1.9.0":{},"1.10.0":{},"2.0.0-beta.1":{}}}"#
    #expect(LatestVersionParser.latestStable(from: Data(json.utf8)) == "1.10.0")
    #expect(LatestVersionParser.latestStable(from: Data(#"{"versions":{"2.0.0-x":{}}}"#.utf8)) == nil)
    #expect(LatestVersionParser.latestStable(from: Data("not json".utf8)) == nil)
}

@Test("Semver compares cores numerically, releases above prereleases")
func semverCompare() {
    #expect(Semver(string: "1.10.0")! > Semver(string: "1.9.0")!)
    #expect(Semver(string: "v2.0.0")! > Semver(string: "2.0.0-beta")!)
    #expect(Semver(string: "1.2")! == Semver(string: "1.2.0")!)
    #expect(Semver(string: "2.0.0-beta.2")! > Semver(string: "2.0.0-beta.1")!)
    #expect(Semver(string: "—") == nil)
    #expect(Semver(string: "") == nil)
}

/// Mutable clock for the cache test; the lock makes the `@Sendable`
/// closure the checker stores safe to call from its actor.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ date: Date) { value = date }
    func now() -> Date { lock.withLock { value } }
    func advance(by seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
}

@Test("Checker caches for an hour, then refetches; force always refetches")
func checkerCache() async throws {
    let fetcher = CountingFetcher(response: .success(Data(#"{"dist-tags":{"latest":"5.0.0"}}"#.utf8)))
    let clock = TestClock(Date(timeIntervalSince1970: 1_000_000))
    let checker = VersionChecker(fetcher: fetcher, now: { clock.now() })

    #expect(try await checker.latestVersion(for: "beta") == "5.0.0")
    #expect(try await checker.latestVersion(for: "beta") == "5.0.0")
    #expect(await fetcher.calls == 1)

    clock.advance(by: 3_601)
    #expect(try await checker.latestVersion(for: "beta") == "5.0.0")
    #expect(await fetcher.calls == 2)

    #expect(try await checker.latestVersion(for: "beta", force: true) == "5.0.0")
    #expect(await fetcher.calls == 3)
}

@Test("Checker surfaces typed errors and update availability")
func checkerErrorsAndAvailability() async {
    let failing = VersionChecker(fetcher: CountingFetcher(response: .failure(.httpStatus(404))))
    do {
        _ = try await failing.latestVersion(for: "gone")
        Issue.record("expected a throw")
    } catch let error as VersionCheckError {
        #expect(error == .httpStatus(404))
    } catch {
        Issue.record("wrong error type: \(error)")
    }

    let checker = VersionChecker(fetcher: CountingFetcher(response: .success(Data("{}".utf8))))
    #expect(await checker.isUpdateAvailable(installed: "1.0.0", latest: "1.0.1"))
    #expect(await !(checker.isUpdateAvailable(installed: "1.0.1", latest: "1.0.1")))
    #expect(await !(checker.isUpdateAvailable(installed: "—", latest: "1.0.1")))
}

@Test("VersionBump names the first differing component (S-056)")
func versionBump() {
    #expect(VersionBump.between(installed: "0.34.6", latest: "0.37.0") == .minor)
    #expect(VersionBump.between(installed: "9.0.0", latest: "10.0.0") == .major)
    #expect(VersionBump.between(installed: "9.0.0", latest: "9.0.7") == .patch)
    #expect(VersionBump.between(installed: "9.0.0", latest: "9.0.0") == nil)
    #expect(VersionBump.between(installed: "9.0.7", latest: "9.0.0") == nil)
    #expect(VersionBump.between(installed: "—", latest: "9.0.0") == nil)
}
