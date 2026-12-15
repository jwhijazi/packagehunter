import Foundation
@testable import PackageHunterKit
import Testing

@Test("Broken links are symlink apps whose target is gone")
func brokenLinks() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write("real/tool", "x", executable: true)
    let ok = ScannedApp(name: "ok", kind: .shell, path: fx.url("bin/ok").path, sourceFolder: fx.url("bin").path,
                        entryType: .symlink, symlinkTarget: fx.url("real/tool").path)
    let dead = ScannedApp(name: "dead", kind: .npm, path: fx.url("bin/dead").path, sourceFolder: fx.url("bin").path,
                          entryType: .symlink, symlinkTarget: fx.url("lib/node_modules/dead/bin/cli").path)
    let plain = ScannedApp(name: "plain", kind: .shell, path: fx.url("bin/plain").path, sourceFolder: fx.url("bin").path,
                           entryType: .binary)
    #expect(HealthFindings.brokenLinks(among: [ok, dead, plain]).map(\.name) == ["dead"])
}

@Test("Shadowed commands group one name found at several paths")
func shadowed() {
    func app(_ name: String, _ path: String) -> ScannedApp {
        ScannedApp(name: name, kind: .shell, path: path, sourceFolder: "/tmp", entryType: .binary)
    }
    let groups = HealthFindings.shadowedCommands(among: [
        app("code", "/a/code"), app("code", "/b/code"), app("git", "/opt/git"), app("code", "/a/code"),
    ])
    #expect(groups.count == 1)
    #expect(groups.first?.name == "code")
    #expect(groups.first?.apps.map(\.path) == ["/a/code", "/b/code"]) // same path twice is not shadowing
}

@Test("Unlinked packages are Cellar versions and node_modules dirs with no command")
func unlinkedPackages() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.mkdir("prefix/bin")
    fx.mkdir("prefix/Cellar/hello/2.12.3/bin")
    fx.mkdir("prefix/Cellar/ca-certificates/2026.1/share")
    fx.mkdir("prefix/lib/node_modules/uuid")
    fx.mkdir("prefix/lib/node_modules/@scope/tool")
    fx.mkdir("prefix/lib/node_modules/libonly")

    let discovered: Set<String> = [
        fx.url("prefix/Cellar/hello/2.12.3").path,
        fx.url("prefix/lib/node_modules/uuid").path,
    ]
    let unlinked = HealthFindings.unlinkedPackagePaths(
        knownFolders: [ScanFolder(url: fx.url("prefix/bin"))],
        discoveredPackageFolders: discovered
    )
    #expect(unlinked.count == 3)
    #expect(unlinked.contains { $0.hasSuffix("Cellar/ca-certificates/2026.1") })
    #expect(unlinked.contains { $0.hasSuffix("lib/node_modules/libonly") })
    #expect(unlinked.contains { $0.hasSuffix("lib/node_modules/@scope/tool") })
    #expect(!unlinked.contains { $0.hasSuffix("Cellar/hello/2.12.3") })
}
