import Foundation
@testable import PackageHunterKit
import Testing

/// Fixture folders on disk: the scanner is exercised exactly as in
/// production, but against a home that cannot pollute a real Mac.
struct Fixture {
    let root: URL
    private let fm = FileManager.default

    init() {
        root = FileManager.default.temporaryDirectory.appending(path: "ph-\(UUID().uuidString)", directoryHint: .isDirectory)
        try! fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func cleanup() {
        try? fm.removeItem(at: root)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try? fm.removeItem(at: root)
    }

    @discardableResult
    func write(_ relative: String, _ contents: String, executable: Bool = false) -> URL {
        let url = root.appending(path: relative)
        try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data(contents.utf8).write(to: url)
        if executable { try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
        return url
    }

    @discardableResult
    func mkdir(_ relative: String) -> URL {
        let url = root.appending(path: relative)
        try! fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func link(_ relative: String, to destination: String) -> URL {
        let url = root.appending(path: relative)
        try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! fm.createSymbolicLink(at: url, withDestinationURL: URL(fileURLWithPath: destination))
        return url
    }

    /// A link whose stored destination is exactly `destinationPath`
    /// (relative stays relative, as `ln -s` shops leave them).
    @discardableResult
    func linkRaw(_ relative: String, destinationPath: String) -> URL {
        let url = root.appending(path: relative)
        try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! fm.createSymbolicLink(atPath: url.path, withDestinationPath: destinationPath)
        return url
    }

    func url(_ relative: String) -> URL { root.appending(path: relative) }
}

@Test("Scan finds executables and app bundles, skips the rest, types each entry")
func scanBasics() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write("bin/toolbin", "12345", executable: true)
    fx.write("bin/pytool", "#!/usr/bin/env python3\nprint(1)\n", executable: true)
    fx.write("bin/notes.txt", "not a command")
    fx.mkdir("bin/somedir")
    fx.write("bin/Fake.app/Contents/MacOS/Fake", "0123456789", executable: true)
    fx.write("swiftbin/fmt", "swiftfmt", executable: true)

    let scanner = FolderScanner(folders: [
        ScanFolder(url: fx.url("bin")),
        ScanFolder(url: fx.url("swiftbin"), isSwiftBin: true),
    ])
    let result = scanner.scan()
    let byName = Dictionary(uniqueKeysWithValues: result.apps.map { ($0.name, $0) })

    #expect(Set(byName.keys) == ["toolbin", "pytool", "Fake.app", "fmt"])
    #expect(byName["toolbin"]?.entryType == .binary)
    #expect(byName["toolbin"]?.kind == .shell)
    #expect(byName["toolbin"]?.sizeBytes == 5)
    #expect(byName["pytool"]?.entryType == .script)
    #expect(byName["pytool"]?.runtimeRequirement == "python3")
    #expect(byName["Fake.app"]?.entryType == .appBundle)
    #expect(byName["Fake.app"]?.sizeBytes == 10)
    #expect(byName["fmt"]?.kind == .swift)
    #expect(result.unreadableFolders.isEmpty)
}

@Test("Scanning the same folder twice never duplicates an app (S-002, S-004 basis)")
func scanDedupes() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write("bin/tool", "x", executable: true)
    let folder = ScanFolder(url: fx.url("bin"))
    let result = FolderScanner(folders: [folder, folder]).scan()
    #expect(result.apps.map(\.path).count == 1)
    #expect(ScanPolicy.shouldScanOnLaunch(existingCount: 0, hasScannedThisLaunch: false))
    #expect(!ScanPolicy.shouldScanOnLaunch(existingCount: 3, hasScannedThisLaunch: false))
    #expect(!ScanPolicy.shouldScanOnLaunch(existingCount: 0, hasScannedThisLaunch: true))
}

@Test("npm bin symlink: kind, package name, version, engines, size without following links, full tree")
func scanNpmPackage() {
    let fx = Fixture()
    defer { fx.cleanup() }
    let manifest = #"{"name":"typescript","version":"5.4.0","dependencies":{"leftpad":"1.0.0"},"engines":{"node":">=18"}}"#
    fx.write("prefix/lib/node_modules/typescript/package.json", manifest)
    fx.write("prefix/lib/node_modules/typescript/bin/tsc", "12345", executable: true)
    fx.write("prefix/lib/node_modules/typescript/data.bin", "1234567")
    fx.write("prefix/lib/node_modules/typescript/node_modules/leftpad/package.json",
             #"{"name":"leftpad","version":"2.0.0","dependencies":{"deep":"1.0.0"}}"#)
    fx.write("prefix/outside.bin", String(repeating: "x", count: 100))
    // A symlink out of the package (must not be counted) and a loop back
    // to an ancestor (must not hang the size walk).
    fx.link("prefix/lib/node_modules/typescript/outside-link", to: fx.url("prefix/outside.bin").path)
    fx.link("prefix/lib/node_modules/typescript/loop", to: fx.url("prefix").path)
    fx.link("prefix/bin/tsc", to: fx.url("prefix/lib/node_modules/typescript/bin/tsc").path)
    // Scoped package.
    fx.write("prefix/lib/node_modules/@scope/tool/package.json", #"{"name":"@scope/tool","version":"1.2.3"}"#)
    fx.write("prefix/lib/node_modules/@scope/tool/cli.js", "run!", executable: true)
    fx.link("prefix/bin/tool", to: fx.url("prefix/lib/node_modules/@scope/tool/cli.js").path)

    let result = FolderScanner(folders: [ScanFolder(url: fx.url("prefix/bin"))]).scan()
    let byName = Dictionary(uniqueKeysWithValues: result.apps.map { ($0.name, $0) })

    let ts = byName["typescript"]
    #expect(ts?.kind == .npm)
    #expect(ts?.entryType == .symlink)
    #expect(ts?.version == "5.4.0")
    #expect(ts?.runtimeRequirement == "node >=18")
    #expect(ts?.symlinkTarget == fx.url("prefix/lib/node_modules/typescript/bin/tsc").path)
    let expectedSize = Int64(manifest.utf8.count + 5 + 7
        + #"{"name":"leftpad","version":"2.0.0","dependencies":{"deep":"1.0.0"}}"#.utf8.count)
    #expect(ts?.sizeBytes == expectedSize)

    let deps = ts?.dependencies ?? []
    #expect(deps.count == 1)
    #expect(deps.first?.name == "leftpad")
    #expect(deps.first?.version == "2.0.0")
    #expect(deps.first?.installed == true)
    #expect(deps.first?.children.first?.name == "deep")
    #expect(deps.first?.children.first?.installed == false)

    #expect(byName["@scope/tool"]?.kind == .npm)
    #expect(byName["@scope/tool"]?.version == "1.2.3")
}

@Test("Dependency tree resolves hoisted siblings and stops at a cycle")
func dependencyCycleAndHoisting() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write("prefix/lib/node_modules/rootpkg/package.json",
             #"{"name":"rootpkg","version":"1.0.0","dependencies":{"shared":"1.0.0"}}"#)
    fx.write("prefix/lib/node_modules/rootpkg/bin/run", "go", executable: true)
    fx.write("prefix/lib/node_modules/shared/package.json",
             #"{"name":"shared","version":"9.0.0","dependencies":{"rootpkg":"1.0.0"}}"#)
    fx.link("prefix/bin/rootcmd", to: fx.url("prefix/lib/node_modules/rootpkg/bin/run").path)

    let result = FolderScanner(folders: [ScanFolder(url: fx.url("prefix/bin"))]).scan()
    let root = result.apps.first { $0.name == "rootpkg" }
    #expect(root?.dependencies.first?.name == "shared")
    #expect(root?.dependencies.first?.version == "9.0.0")
    #expect(root?.dependencies.first?.children.first?.name == "rootpkg")
    #expect(root?.dependencies.first?.children.first?.isCycle == true)
    #expect(root?.dependencies.first?.children.first?.children.isEmpty == true)
}

@Test("Broken symlinks are found, shell and npm alike")
func brokenSymlinks() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.link("bin/brokenlink", to: fx.url("bin/missing").path)
    fx.link("bin/gone", to: fx.url("lib/node_modules/gone/bin/gone").path)

    let result = FolderScanner(folders: [ScanFolder(url: fx.url("bin"))]).scan()
    let byName = Dictionary(uniqueKeysWithValues: result.apps.map { ($0.name, $0) })
    #expect(byName["brokenlink"]?.entryType == .symlink)
    #expect(byName["brokenlink"]?.kind == .shell)
    #expect(byName["brokenlink"]?.sizeBytes == 0)
    #expect(byName["gone"]?.kind == .npm)
    #expect(byName["gone"]?.entryType == .symlink)
    #expect(byName["gone"]?.version == "—")
}

@Test("A symlink chain resolves to the final file and counts its size once")
func symlinkChain() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write("real/docker-tools", "0123456789", executable: true)
    // The chain OrbStack-like: bin/docker -> ../xbin/docker -> ../real/docker-tools,
    // each hop stored relative to the folder holding its link.
    fx.linkRaw("xbin/docker", destinationPath: "../real/docker-tools")
    fx.linkRaw("bin/docker", destinationPath: "../xbin/docker")

    let result = FolderScanner(folders: [ScanFolder(url: fx.url("bin"))]).scan()
    #expect(result.apps.count == 1)
    #expect(result.apps.first?.name == "docker")
    #expect(result.apps.first?.entryType == .symlink)
    #expect(result.apps.first?.symlinkTarget.hasSuffix("real/docker-tools") == true)
    #expect(result.apps.first?.sizeBytes == 10)
}

@Test("Known folders include fnm installs, exclude Apple system folders, skip missing ones")
func knownFolders() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.mkdir(".local/share/fnm/node-versions/v22.0.0/installation/bin")
    fx.mkdir(".swiftpm/bin")
    let folders = ScanFolder.knownFolders(home: fx.root)
    let paths = folders.map(\.url.path)
    // contentsOfDirectory canonicalizes /var to /private/var, so compare suffixes.
    #expect(paths.contains { $0.hasSuffix(".local/share/fnm/node-versions/v22.0.0/installation/bin") })
    #expect(folders.first { $0.isSwiftBin }?.url.path.hasSuffix(".swiftpm/bin") == true)
    for system in ["/usr/bin", "/bin", "/usr/sbin", "/sbin"] {
        #expect(!paths.contains(system))
    }
    // Missing folders are skipped silently; a file where a folder should
    // be is reported unreadable, without losing the other folders' apps.
    fx.write("binfile", "x")
    fx.write("bin/tool", "y", executable: true)
    let result = FolderScanner(folders: [
        ScanFolder(url: fx.url("does-not-exist")),
        ScanFolder(url: fx.url("binfile")),
        ScanFolder(url: fx.url("bin")),
    ]).scan()
    #expect(result.apps.map(\.name) == ["tool"])
    #expect(result.unreadableFolders == [fx.url("binfile").path])
}
