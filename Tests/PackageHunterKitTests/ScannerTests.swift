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

@Test("Core marking: foundation names in manager locations only")
func coreMarking() {
    let fx = Fixture()
    defer { fx.cleanup() }
    // Manager-owned locations.
    fx.write("homebrew/bin/brew", "#!/bin/bash\n", executable: true)
    fx.write("homebrew/bin/git", "git", executable: true)
    fx.write("homebrew/bin/openssl", "ssl", executable: true)
    fx.write("homebrew/bin/swiftformat", "fmt", executable: true)
    // A personal script with a foundation name, outside any manager folder.
    fx.write("personal/bin/git", "#!/bin/sh\necho mine\n", executable: true)
    fx.write("personal/bin/node", "not the runtime", executable: true)
    // fnm-managed node + npm (npm via its node_modules symlink).
    fx.write("fnm/node-versions/v22/installation/bin/node", "node", executable: true)
    fx.write("fnm/node-versions/v22/installation/lib/node_modules/npm/package.json", #"{"name":"npm","version":"11.0.0"}"#)
    fx.write("fnm/node-versions/v22/installation/lib/node_modules/npm/bin/npm-cli.js", "run", executable: true)
    fx.link("fnm/node-versions/v22/installation/bin/npm",
            to: fx.url("fnm/node-versions/v22/installation/lib/node_modules/npm/bin/npm-cli.js").path)
    // Homebrew-python behind a plain ~/.local/bin link (Cellar target).
    fx.write("Cellar/python@3.15/3.15.0/bin/python3.15", "py", executable: true)
    fx.link("local/bin/python3.15", to: fx.url("Cellar/python@3.15/3.15.0/bin/python3.15").path)
    fx.write("swiftbin/swiftformat", "fmt", executable: true)

    let homebrewBin = ScanFolder(url: fx.url("homebrew/bin"))
    let result = FolderScanner(folders: [
        homebrewBin,
        ScanFolder(url: fx.url("personal/bin")),
        ScanFolder(url: fx.url("fnm/node-versions/v22/installation/bin")),
        ScanFolder(url: fx.url("local/bin")),
        ScanFolder(url: fx.url("swiftbin"), isSwiftBin: true),
    ]).scan()
    // Entry paths come back canonicalized (/private/var), so match on
    // name plus the fixture folder suffix instead of full paths.
    func core(_ relative: String) -> Bool? {
        let folder = (relative as NSString).deletingLastPathComponent
        let file = (relative as NSString).lastPathComponent
        return result.apps.first { $0.name == file && $0.sourceFolder.hasSuffix(folder) }?.isCore
    }
    #expect(core("homebrew/bin/brew") == true)
    #expect(core("homebrew/bin/git") == true)
    #expect(core("homebrew/bin/openssl") == true)
    #expect(core("homebrew/bin/swiftformat") == false)
    #expect(core("personal/bin/git") == false)
    #expect(core("personal/bin/node") == false)
    #expect(core("fnm/node-versions/v22/installation/bin/node") == true)
    #expect(core("fnm/node-versions/v22/installation/bin/npm") == true)
    #expect(core("local/bin/python3.15") == true)
    #expect(core("swiftbin/swiftformat") == false)

    // The pure classifier agrees, including the python3.x spelling.
    #expect(CoreClassifier.isCore(name: "python3.15", kind: .shell, sourceFolder: "/opt/homebrew/bin", symlinkTarget: ""))
    #expect(!CoreClassifier.isCore(name: "python3x", kind: .shell, sourceFolder: "/opt/homebrew/bin", symlinkTarget: ""))
    #expect(!CoreClassifier.isCore(name: "git", kind: .shell, sourceFolder: "/Users/jalal/bin", symlinkTarget: ""))
    #expect(CoreClassifier.isCore(name: "python3.15", kind: .shell, sourceFolder: "/Users/jalal/.local/bin",
                                  symlinkTarget: "/Users/jalal/.local/share/uv/python/cpython-3.15-macos-aarch64-none/bin/python3.15"))
}

@Test("Homebrew links classify by Cellar formula and version, sized by the formula dir")
func homebrewClassification() {
    let fx = Fixture()
    defer { fx.cleanup() }
    // openssl@4 formula: bin file (6 bytes) plus a data file (5) in the
    // version dir — Size on Disk must be the whole directory, not the
    // linked binary alone.
    fx.write("prefix/Cellar/openssl@4/4.1.1/bin/openssl", "123456", executable: true)
    fx.write("prefix/Cellar/openssl@4/4.1.1/share/data.txt", "12345")
    fx.link("prefix/bin/openssl", to: fx.url("prefix/Cellar/openssl@4/4.1.1/bin/openssl").path)
    // The brew binary itself targets Homebrew/bin — outside the Cellar.
    fx.write("prefix/Homebrew/bin/brew", "#!/bin/bash\n", executable: true)
    fx.link("prefix/bin/brew", to: fx.url("prefix/Homebrew/bin/brew").path)

    let result = FolderScanner(folders: [ScanFolder(url: fx.url("prefix/bin"))]).scan()
    let byName = Dictionary(uniqueKeysWithValues: result.apps.map { ($0.name, $0) })

    #expect(byName["openssl"]?.kind == .brew)
    #expect(byName["openssl"]?.formula == "openssl@4")
    #expect(byName["openssl"]?.version == "4.1.1")
    #expect(byName["openssl"]?.sizeBytes == 11)
    #expect(byName["brew"]?.kind == .shell)
    #expect(byName["brew"]?.formula.isEmpty == true)

    #expect(BrewClassifier.classify(resolvedPath: "/opt/homebrew/Cellar/hello/2.12.3/bin/hello")
        == BrewInfo(formula: "hello", version: "2.12.3", cellarPath: "/opt/homebrew/Cellar/hello/2.12.3"))
    #expect(BrewClassifier.classify(resolvedPath: "/opt/homebrew/Homebrew/bin/brew") == nil)
    #expect(AppKind.brew.label == "Homebrew")
}

@Test("Applications folders classify bundles as App kind, sized whole, versioned from Info.plist")
func applicationsClassification() {
    let fx = Fixture()
    defer { fx.cleanup() }
    let plist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict>
    <key>CFBundleShortVersionString</key><string>3.2.1</string>
    <key>CFBundleVersion</key><string>99</string>
    </dict></plist>
    """
    fx.write("Applications/Fake.app/Contents/Info.plist", plist)
    fx.write("Applications/Fake.app/Contents/MacOS/fake", "12345678", executable: true)
    fx.write("elsewhere/Linked.app/Contents/Info.plist", plist.replacingOccurrences(of: "3.2.1", with: "1.0.0"))
    fx.write("elsewhere/Linked.app/Contents/MacOS/linked", "1234", executable: true)
    fx.link("Applications/Linked.app", to: fx.url("elsewhere/Linked.app").path)
    fx.write("Applications/notes.txt", "not an app")

    let result = FolderScanner(folders: [
        ScanFolder(url: fx.url("Applications"), isApplications: true),
    ]).scan()
    let byName = Dictionary(uniqueKeysWithValues: result.apps.map { ($0.name, $0) })

    #expect(byName["Fake.app"]?.kind == .app)
    #expect(byName["Fake.app"]?.entryType == .appBundle)
    #expect(byName["Fake.app"]?.version == "3.2.1")
    #expect(byName["Fake.app"]?.sizeBytes == Int64(plist.utf8.count + 8))
    #expect(byName["Linked.app"]?.kind == .app)
    #expect(byName["Linked.app"]?.version == "1.0.0")
    #expect(byName["notes.txt"] == nil)

    // The known list includes both Applications folders, no system ones.
    let known = ScanFolder.knownFolders(home: fx.root).map(\.url.path)
    #expect(known.contains("/Applications"))
    #expect(!known.contains("/System/Applications"))
    #expect(!known.contains("/System/Library/CoreServices/Applications"))
}

@Test("Swift packages: roots at depth 1–2, DerivedData checkouts, git version, manifest deps")
func swiftPackageEnumeration() throws {
    let fx = Fixture()
    defer { fx.cleanup() }
    let manifestA = """
    // swift-tools-version: 6.0
    import PackageDescription
    let package = Package(name: "pkgA", dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.0.0"),
        .package(name: "LocalKit", path: "../LocalKit"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.0.0"),
    ])
    """
    fx.write("Developer/pkgA/Package.swift", manifestA)
    fx.write("Developer/pkgA/extra.txt", "0123456789")
    fx.write("Developer/group/pkgB/Package.swift", "// swift-tools-version: 6.0\n")
    fx.write("Developer/group/sub/pkgC/Package.swift", "// deep\n")
    fx.write("Developer/pkgA/Examples/inner/Package.swift", "// nested in a package\n")
    fx.write("Library/Developer/Xcode/DerivedData/Proj-x/SourcePackages/checkouts/depPkg/Package.swift", "// dep\n")

    // pkgA is a tiny tagged git repo: version must be the tag.
    let git = "/usr/bin/git"
    func runGit(_ dir: URL, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(filePath: git)
        p.arguments = ["-C", dir.path] + args
        p.standardOutput = Pipe(); p.standardError = Pipe()
        try! p.run(); p.waitUntilExit()
    }
    let pkgA = fx.url("Developer/pkgA")
    runGit(pkgA, ["init", "-q"])
    runGit(pkgA, ["config", "user.email", "t@example.com"])
    runGit(pkgA, ["config", "user.name", "T"])
    runGit(pkgA, ["add", "."])
    runGit(pkgA, ["commit", "-qm", "init"])
    runGit(pkgA, ["tag", "v1.2.3"])

    let result = FolderScanner(folders: [
        ScanFolder(url: fx.url("Developer"), isPackageRoot: true),
        ScanFolder(url: fx.url("Library/Developer/Xcode/DerivedData"), isDerivedData: true),
    ]).scan()
    let byName = Dictionary(uniqueKeysWithValues: result.apps.map { ($0.name, $0) })

    #expect(Set(byName.keys) == ["pkgA", "pkgB", "depPkg"])
    #expect(byName["pkgA"]?.kind == .swiftPackage)
    #expect(byName["pkgA"]?.entryType == .packageFolder)
    #expect(byName["pkgA"]?.version == "v1.2.3")
    #expect(byName["pkgA"]?.isGitRepo == true)
    #expect(byName["pkgA"]?.dependencies.map(\.name) == ["LocalKit", "swift-argument-parser"])
    #expect(byName["pkgB"]?.version == "—")
    #expect(byName["pkgB"]?.isGitRepo == false)
    #expect(byName["depPkg"]?.sourceFolder.hasSuffix("checkouts") == true)
    #expect(SwiftPackageManifest.dependencies(in: manifestA) == ["LocalKit", "swift-argument-parser"])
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
    // Custom folders join as both bin folders and package roots.
    let withCustom = ScanFolder.knownFolders(home: fx.root, customFolders: ["/tmp/my-tools"])
    #expect(withCustom.contains { $0.url.path == "/tmp/my-tools" && !$0.isPackageRoot && !$0.isSwiftBin })
    #expect(withCustom.contains { $0.url.path == "/tmp/my-tools" && $0.isPackageRoot })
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
