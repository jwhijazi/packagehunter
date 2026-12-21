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
    // S-053: grouped by package folder; the bin link is its executable.
    #expect(ts?.entryType == .packageFolder)
    #expect(ts?.path == fx.url("prefix/lib/node_modules/typescript").path)
    #expect(ts?.executablePaths.count == 1 && ts?.executablePaths.first?.hasSuffix("prefix/bin/tsc") == true)
    #expect(ts?.version == "5.4.0")
    #expect(ts?.runtimeRequirement == "node >=18")
    #expect(ts?.symlinkTarget.isEmpty == true)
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
    // The python3.15 link groups under its formula name (S-043) and
    // stays Core via the versioned-formula base name.
    #expect(result.apps.first { $0.formula == "python@3.15" }?.isCore == true)
    #expect(core("swiftbin/swiftformat") == false)

    // The pure classifier agrees, including the python3.x spelling
    // and versioned formula names (openssl@4, S-043).
    #expect(CoreClassifier.isCore(name: "openssl@4", kind: .brew, sourceFolder: "/opt/homebrew/bin", symlinkTarget: ""))
    #expect(CoreClassifier.isCore(name: "python@3.15", kind: .brew, sourceFolder: "/opt/homebrew/bin", symlinkTarget: ""))
    #expect(CoreClassifier.isCore(name: "python3.15", kind: .shell, sourceFolder: "/opt/homebrew/bin", symlinkTarget: ""))
    #expect(!CoreClassifier.isCore(name: "python3x", kind: .shell, sourceFolder: "/opt/homebrew/bin", symlinkTarget: ""))
    #expect(!CoreClassifier.isCore(name: "git", kind: .shell, sourceFolder: "/Users/jalal/bin", symlinkTarget: ""))
    #expect(CoreClassifier.isCore(name: "python3.15", kind: .shell, sourceFolder: "/Users/jalal/.local/bin",
                                  symlinkTarget: "/Users/jalal/.local/share/uv/python/cpython-3.15-macos-aarch64-none/bin/python3.15"))
}

@Test("Homebrew bins group into one row per formula, executables gathered (S-043)")
func homebrewGrouping() {
    let fx = Fixture()
    defer { fx.cleanup() }
    for tool in ["lz4", "lz4c", "lz4cat"] {
        fx.write("prefix/Cellar/lz4/1.11.1/bin/\(tool)", "x", executable: true)
        fx.link("prefix/bin/\(tool)", to: fx.url("prefix/Cellar/lz4/1.11.1/bin/\(tool)").path)
    }

    let result = FolderScanner(folders: [ScanFolder(url: fx.url("prefix/bin"))]).scan()
    let brewRows = result.apps.filter { $0.kind == .brew }

    #expect(brewRows.count == 1)
    #expect(brewRows.first?.name == "lz4")
    #expect(brewRows.first?.formula == "lz4")
    #expect(brewRows.first?.path.hasSuffix("Cellar/lz4/1.11.1") == true)
    #expect(brewRows.first?.entryType == .packageFolder)
    #expect(brewRows.first?.symlinkTarget.isEmpty == true)
    #expect(brewRows.first?.executablePaths.map { ($0 as NSString).lastPathComponent }.sorted()
        == ["lz4", "lz4c", "lz4cat"])
    // No brew ran: dependencies are honestly unknown, not "none".
    #expect(brewRows.first?.brewDepsFetched == false)
}

@Test("brew installed packages complete the scan: library formulae, deps, casks (S-043)")
func brewInstalledPackages() {
    let fx = Fixture()
    defer { fx.cleanup() }
    for tool in ["adaparse", "adig"] {
        fx.write("prefix/Cellar/ada-url/4.1.1_1/bin/\(tool)", "x", executable: true)
        fx.link("prefix/bin/\(tool)", to: fx.url("prefix/Cellar/ada-url/4.1.1_1/bin/\(tool)").path)
    }
    fx.write("prefix/Cellar/abseil/1.0/lib/libabseil.dylib", "lib")
    // A cask: its app bundle in Applications, its binary link in bin.
    fx.mkdir("Applications/AltTab.app/Contents/MacOS")
    fx.write("Applications/AltTab.app/Contents/Info.plist",
             "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>CFBundleShortVersionString</key><string>11.11.0</string></dict></plist>")
    fx.write("prefix/Caskroom/alt-tab/11.11.0/alttab", "x", executable: true)
    fx.link("prefix/bin/alttab", to: fx.url("prefix/Caskroom/alt-tab/11.11.0/alttab").path)

    let appPath = fx.url("Applications/AltTab.app").path
    let cellar = fx.url("prefix/Cellar").path
    let json = "{\"formulae\":["
        + "{\"name\":\"ada-url\",\"desc\":\"URL parser\",\"homepage\":\"https://ada-url.com\","
        + "\"versions\":{\"stable\":\"4.1.1\"},\"linked_keg\":\"4.1.1_1\","
        + "\"installed\":[{\"version\":\"4.1.1_1\",\"sbom\":\"\(cellar)/ada-url/4.1.1_1/sbom.spdx.json\","
        + "\"runtime_dependencies\":[{\"full_name\":\"fmt\",\"version\":\"12.2.1\"},"
        + "{\"full_name\":\"homebrew/core/simdutf\",\"version\":\"9.5.0\"}]}]},"
        + "{\"name\":\"fmt\",\"desc\":\"Formatting library\",\"versions\":{\"stable\":\"12.2.1\"},"
        + "\"installed\":[{\"version\":\"12.2.1\",\"sbom\":\"\(cellar)/fmt/12.2.1/sbom.spdx.json\",\"runtime_dependencies\":[]}]},"
        + "{\"name\":\"abseil\",\"desc\":\"C++ Common Libraries\",\"versions\":{\"stable\":\"1.0\"},"
        + "\"installed\":[{\"version\":\"1.0\",\"sbom\":\"\(cellar)/abseil/1.0/sbom.spdx.json\",\"runtime_dependencies\":[]}]}],"
        + "\"casks\":[{\"token\":\"alt-tab\",\"desc\":\"Enable Windows-like alt-tab\","
        + "\"homepage\":\"https://alt-tab.app\",\"version\":\"11.11.0\",\"installed\":\"11.11.0\","
        + "\"artifacts\":[{\"app\":[\"AltTab.app\"],\"target\":\"\(appPath)\"}]}]}"
    let packages = ManagerCommands.parseBrewInstalled(Data(json.utf8))
    #expect(packages.count == 4)

    let result = FolderScanner(
        folders: [
            ScanFolder(url: fx.url("prefix/bin")),
            ScanFolder(url: fx.url("Applications"), isApplications: true),
        ],
        brewPackages: packages).scan()
    let byFormula = Dictionary(uniqueKeysWithValues:
        result.apps.filter { $0.kind == .brew }.map { ($0.formula, $0) })

    // One row per package, whatever its bin links.
    #expect(Set(byFormula.keys) == ["ada-url", "fmt", "abseil", "alt-tab"])
    #expect(result.apps.filter { $0.name == "ada-url" }.count == 1)
    #expect(byFormula["ada-url"]?.executablePaths.map { ($0 as NSString).lastPathComponent }.sorted()
        == ["adaparse", "adig"])
    #expect(byFormula["ada-url"]?.dependencies.map(\.name) == ["fmt", "simdutf"])
    #expect(byFormula["ada-url"]?.dependencies.first?.installed == true)
    #expect(byFormula["ada-url"]?.dependencies.last?.installed == false)
    #expect(byFormula["ada-url"]?.brewDepsFetched == true)
    // Library formula with no bin link still gets its row.
    #expect(byFormula["abseil"]?.summary == "C++ Common Libraries")
    #expect(byFormula["abseil"]?.executablePaths.isEmpty == true)
    // The cask merged into its bundle row; its bin link folded in.
    #expect(byFormula["alt-tab"]?.isCask == true)
    #expect(byFormula["alt-tab"]?.entryType == .appBundle)
    #expect(byFormula["alt-tab"]?.executablePaths.first?.hasSuffix("prefix/bin/alttab") == true)
    #expect(!result.apps.contains { $0.kind == .shell && $0.path.hasSuffix("bin/alttab") })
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

    // S-043: the row is the formula, with the bin link as its executable.
    #expect(byName["openssl@4"]?.kind == .brew)
    #expect(byName["openssl@4"]?.formula == "openssl@4")
    #expect(byName["openssl@4"]?.version == "4.1.1")
    #expect(byName["openssl@4"]?.sizeBytes == 11)
    #expect(byName["openssl@4"]?.path.hasSuffix("Cellar/openssl@4/4.1.1") == true)
    #expect(byName["openssl@4"]?.executablePaths.first?.hasSuffix("prefix/bin/openssl") == true)
    #expect(byName["openssl@4"]?.isCore == true)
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

@Test("Bun globals classify by install/global target with manifest version (S-052)")
func bunClassification() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write(".bun/install/global/node_modules/cowsay/package.json",
             #"{"name":"cowsay","version":"1.6.0","license":"MIT","repository":{"url":"git+https://github.com/eknuth/cowsay-js.git"}}"#)
    fx.write(".bun/install/global/node_modules/cowsay/bin/cowsay", "moo", executable: true)
    fx.link(".bun/bin/cowsay", to: fx.url(".bun/install/global/node_modules/cowsay/bin/cowsay").path)
    fx.write(".bun/bin/bun", "bunbinary", executable: true)

    let result = FolderScanner(folders: [ScanFolder(url: fx.url(".bun/bin"))]).scan()
    let byName = Dictionary(uniqueKeysWithValues: result.apps.map { ($0.name, $0) })

    #expect(byName["cowsay"]?.kind == .bun)
    #expect(byName["cowsay"]?.version == "1.6.0")
    #expect(byName["cowsay"]?.license == "MIT")
    #expect(byName["cowsay"]?.repositoryURL == "https://github.com/eknuth/cowsay-js")
    // S-053: grouped — the bin link is the row's executable.
    #expect(byName["cowsay"]?.executablePaths.first?.hasSuffix(".bun/bin/cowsay") == true)
    #expect(byName["bun"]?.kind == .shell)
    #expect(byName["bun"]?.isCore == true)
}

@Test("npm and Bun bins group by package folder, never by name (S-053)")
func npmBinGrouping() {
    let fx = Fixture()
    defer { fx.cleanup() }
    for (prefix, version) in [("one", "1.2.3"), ("two", "9.9.9")] {
        fx.write("\(prefix)/lib/node_modules/multi/package.json",
                 "{\"name\":\"multi\",\"version\":\"\(version)\"}")
        fx.write("\(prefix)/lib/node_modules/multi/bin/a", "a", executable: true)
        fx.write("\(prefix)/lib/node_modules/multi/bin/b", "b", executable: true)
        fx.link("\(prefix)/bin/a", to: fx.url("\(prefix)/lib/node_modules/multi/bin/a").path)
        fx.link("\(prefix)/bin/b", to: fx.url("\(prefix)/lib/node_modules/multi/bin/b").path)
    }
    // Bun multi-bin package in the global install dir.
    fx.write(".bun/install/global/node_modules/bunmulti/package.json",
             #"{"name":"bunmulti","version":"3.0.0"}"#)
    fx.write(".bun/install/global/node_modules/bunmulti/bin/x", "x", executable: true)
    fx.write(".bun/install/global/node_modules/bunmulti/bin/y", "y", executable: true)
    fx.link(".bun/bin/x", to: fx.url(".bun/install/global/node_modules/bunmulti/bin/x").path)
    fx.link(".bun/bin/y", to: fx.url(".bun/install/global/node_modules/bunmulti/bin/y").path)
    // Broken link: package folder gone, must stay an individual row.
    fx.mkdir("dead/bin")
    fx.link("dead/bin/dead", to: fx.url("gone/node_modules/deadpkg/bin/dead").path)

    let result = FolderScanner(folders: [
        ScanFolder(url: fx.url("one/bin")),
        ScanFolder(url: fx.url("two/bin")),
        ScanFolder(url: fx.url(".bun/bin")),
        ScanFolder(url: fx.url("dead/bin")),
    ]).scan()

    let multi = result.apps.filter { $0.name == "multi" }
    #expect(multi.count == 2)
    let first = multi.first { $0.version == "1.2.3" }
    #expect(first?.path.hasSuffix("one/lib/node_modules/multi") == true)
    #expect(first?.entryType == .packageFolder)
    #expect(first?.executablePaths.map { ($0 as NSString).lastPathComponent }.sorted() == ["a", "b"])
    let second = multi.first { $0.version == "9.9.9" }
    #expect(second?.path.hasSuffix("two/lib/node_modules/multi") == true)

    let bunRows = result.apps.filter { $0.kind == .bun }
    #expect(bunRows.count == 1)
    #expect(bunRows.first?.name == "bunmulti")
    #expect(bunRows.first?.executablePaths.map { ($0 as NSString).lastPathComponent }.sorted() == ["x", "y"])

    let dead = result.apps.first { $0.name == "deadpkg" }
    #expect(dead?.kind == .npm)
    #expect(dead?.entryType == .symlink)
}

@Test("Targeted rescan picks only the source folder a row came from")
func rescanTargets() {
    let fx = Fixture()
    defer { fx.cleanup() }
    let custom = fx.url("custom").path
    let folders = ScanFolder.knownFolders(home: fx.root, customFolders: [custom])
    let binRow = ScannedApp(name: "tool", kind: .shell,
                            path: fx.url("bin/tool").path,
                            sourceFolder: fx.url("bin").path, entryType: .binary)
    let customRow = ScannedApp(name: "ctool", kind: .shell,
                               path: "\(custom)/ctool", sourceFolder: custom, entryType: .binary)
    let rustRow = ScannedApp(name: "rg", kind: .rust, path: "/elsewhere/bin/rg",
                             sourceFolder: "/elsewhere/bin", entryType: .binary, formula: "ripgrep")
    let packageRow = ScannedApp(name: "pkg", kind: .swiftPackage,
                                path: fx.url("Developer/Project/pkg").path,
                                sourceFolder: fx.url("Developer/Project").path,
                                entryType: .packageFolder)
    let picked = ScanFolder.rescanFolders(for: [binRow, customRow, rustRow, packageRow], among: folders)
    // The bin rows map to their exact known folders: /opt/homebrew/bin
    // is skipped here because there is no matching row for it.
    #expect(picked.contains { $0.url.path == fx.url("bin").path && !$0.isPackageRoot })
    // Custom folders appear twice (plain + package root); bin rows use
    // the plain folder only.
    #expect(picked.filter { $0.url.path == custom }.count == 1)
    #expect(picked.first { $0.url.path == custom }?.isPackageRoot == false)
    // Unknown rust source keeps the rust flag so crates still group.
    #expect(picked.first { $0.url.path == "/elsewhere/bin" }?.isRustBin == true)
    // Swift packages rescan their own parent folder, never the whole
    // Developer root.
    let packageFolder = picked.first { $0.url.path == fx.url("Developer/Project").path }
    #expect(packageFolder?.isPackageRoot == true)
    #expect(!picked.contains { $0.url.path == fx.url("Developer").path })

    // Ownership: exact bin source and packages under a package root.
    let binFolder = ScanFolder(url: fx.url("bin"))
    #expect(binFolder.owns(binRow))
    #expect(!binFolder.owns(packageRow))
    let packageRoot = ScanFolder(url: fx.url("Developer/Project"), isPackageRoot: true)
    #expect(packageRoot.owns(packageRow))
    #expect(!packageRoot.owns(binRow))
}

@Test("Targeted scan reads context folders without enumerating them")
func targetedScanContext() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write(".local/share/uv/tools/ruff/uv-receipt.toml", """
    [tool]
    requirements = [{ name = "ruff" }]
    entrypoints = [
        { name = "ruff", install-path = "\(fx.url(".local/bin/ruff").path)", from = "ruff" },
    ]
    """)
    fx.write(".local/share/uv/tools/ruff/lib/python3.15/site-packages/ruff-0.14.0.dist-info/METADATA", """
    Metadata-Version: 2.4
    Name: ruff
    Version: 0.14.0
    """)
    fx.write(".local/share/uv/tools/ruff/bin/ruff", "binary", executable: true)
    fx.link(".local/bin/ruff", to: fx.url(".local/share/uv/tools/ruff/bin/ruff").path)
    fx.write(".local/share/uv/python/cpython-3.15.0/bin/python3.15", "binary", executable: true)

    let context = [
        ScanFolder(url: fx.url(".local/bin")),
        ScanFolder(url: fx.url(".local/share/uv/tools"), isUvToolRoot: true),
        ScanFolder(url: fx.url(".local/share/uv/python"), isPythonRoot: true),
    ]
    let result = FolderScanner(folders: context, enumeratedFolders: [context[0]]).scan()
    let ruff = result.apps.first { $0.name == "ruff" }
    #expect(ruff?.kind == .python)
    #expect(ruff?.version == "0.14.0")
    #expect(ruff?.formula == "ruff")
    // The python root was context only: its interpreter row is not scanned.
    #expect(result.apps.allSatisfy { $0.kind != .python || $0.formula == "ruff" })
}
