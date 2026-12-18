import Foundation
@testable import PackageHunterKit
import Testing

@Test("README extraction skips HTML, headings, images, and badges to the first real paragraph")
func readmeExtraction() {
    let readme = """
    <p align="center">
      <img src="docs/images/app-icon.png" width="128" alt="vNotes app icon">
    </p>

    <h1 align="center">vNotes</h1>

    <p align="center">
      <strong>A calm, fast Markdown notebook for macOS.</strong><br>
      Plain files on your Mac — no account, no cloud, no lock-in.
    </p>

    <p align="center">
      <a href="https://example.com/releases"><img src="https://img.shields.io/github/v/release/x/y?style=for-the-badge" alt="Latest release"></a>
    </p>

    # vNotes

    A second paragraph that must not be included.
    """
    #expect(SummaryExtractor.firstMeaningfulParagraph(in: readme)
        == "A calm, fast Markdown notebook for macOS. Plain files on your Mac — no account, no cloud, no lock-in.")
}

@Test("Script header summary joins leading comments and stops at code")
func scriptHeader() {
    let script = "#!/bin/bash\n# Backup helper\n# Restores from snapshots.\n\necho start\n# ignored\n"
    #expect(SummaryExtractor.scriptHeaderSummary(in: script) == "Backup helper Restores from snapshots.")
    #expect(SummaryExtractor.scriptHeaderSummary(in: "#!/bin/sh\necho hi\n") == "")
}

@Test("npm summary prefers package.json description, falls back to README")
func npmSummaries() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write("prefix/lib/node_modules/withdesc/package.json",
             #"{"name":"withdesc","version":"1.0.0","description":"Does **useful** `things`."}"#)
    fx.write("prefix/lib/node_modules/withdesc/bin/withdesc", "x", executable: true)
    fx.write("prefix/lib/node_modules/withreadme/package.json",
             #"{"name":"withreadme","version":"2.0.0"}"#)
    fx.write("prefix/lib/node_modules/withreadme/bin/withreadme", "x", executable: true)
    fx.write("prefix/lib/node_modules/withreadme/README.md",
             "# WithReadme\n\n![badge](https://img.shields.io/x)\n\nReads files and makes tea.\n")
    fx.link("prefix/bin/withdesc", to: fx.url("prefix/lib/node_modules/withdesc/bin/withdesc").path)
    fx.link("prefix/bin/withreadme", to: fx.url("prefix/lib/node_modules/withreadme/bin/withreadme").path)

    let result = FolderScanner(folders: [ScanFolder(url: fx.url("prefix/bin"))]).scan()
    let byName = Dictionary(uniqueKeysWithValues: result.apps.map { ($0.name, $0) })
    #expect(byName["withdesc"]?.summary == "Does useful things.")
    #expect(byName["withreadme"]?.summary == "Reads files and makes tea.")
}

@Test("Swift package summary comes from its README; script summary from its header")
func swiftAndScriptSummaries() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write("Developer/swiftthing/Package.swift", "// swift-tools-version: 6.0\n")
    fx.write("Developer/swiftthing/README.md", "# SwiftThing\n\nParses things quickly.\n")
    fx.write("bin/tool", "#!/bin/sh\n# Does the thing\n# Very well.\necho go\n", executable: true)
    let result = FolderScanner(folders: [
        ScanFolder(url: fx.url("Developer"), isPackageRoot: true),
        ScanFolder(url: fx.url("bin")),
    ]).scan()
    let byName = Dictionary(uniqueKeysWithValues: result.apps.map { ($0.name, $0) })
    #expect(byName["swiftthing"]?.summary == "Parses things quickly.")
    #expect(byName["tool"]?.summary == "Does the thing Very well.")
}

@Test("Homepage normalization: git+ and .git stripped, SSH becomes https, non-http rejected")
func homepageNormalization() {
    #expect(FolderScanner.normalizedHomepage("git+https://github.com/uuidjs/uuid.git") == "https://github.com/uuidjs/uuid")
    #expect(FolderScanner.normalizedHomepage("git@github.com:jwhijazi/vNotes.git") == "https://github.com/jwhijazi/vNotes")
    #expect(FolderScanner.normalizedHomepage("https://example.com/page#readme") == "https://example.com/page#readme")
    #expect(FolderScanner.normalizedHomepage("ftp://example.com/x") == nil)
    #expect(FolderScanner.normalizedHomepage("  ") == nil)
}

@Test("npm homepage prefers homepage, falls back to repository")
func npmHomepageFallback() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write("prefix/lib/node_modules/withhp/package.json",
             #"{"name":"withhp","version":"1.0.0","homepage":"https://withhp.dev","repository":{"url":"git+https://github.com/x/withhp.git"}}"#)
    fx.write("prefix/lib/node_modules/withhp/bin/withhp", "x", executable: true)
    fx.write("prefix/lib/node_modules/repofallback/package.json",
             #"{"name":"repofallback","version":"1.0.0","repository":{"url":"git@github.com:x/repofallback.git"}}"#)
    fx.write("prefix/lib/node_modules/repofallback/bin/repofallback", "x", executable: true)
    fx.link("prefix/bin/withhp", to: fx.url("prefix/lib/node_modules/withhp/bin/withhp").path)
    fx.link("prefix/bin/repofallback", to: fx.url("prefix/lib/node_modules/repofallback/bin/repofallback").path)

    let result = FolderScanner(folders: [ScanFolder(url: fx.url("prefix/bin"))]).scan()
    let byName = Dictionary(uniqueKeysWithValues: result.apps.map { ($0.name, $0) })
    #expect(byName["withhp"]?.homepage == "https://withhp.dev")
    #expect(byName["repofallback"]?.homepage == "https://github.com/x/repofallback")
}

@Test("Swift package homepage comes from its origin remote")
func swiftRemoteHomepage() throws {
    let fx = Fixture()
    defer { fx.cleanup() }
    let dir = fx.mkdir("Developer/thingpkg")
    fx.write("Developer/thingpkg/Package.swift", "// swift-tools-version: 6.0\n")
    let git = "/usr/bin/git"
    func runGit(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(filePath: git)
        p.arguments = ["-C", dir.path] + args
        p.standardOutput = Pipe(); p.standardError = Pipe()
        try p.run(); p.waitUntilExit()
    }
    try runGit(["init", "-q"])
    try runGit(["remote", "add", "origin", "git@github.com:jwhijazi/vNotes.git"])

    let result = FolderScanner(folders: [ScanFolder(url: fx.url("Developer"), isPackageRoot: true)]).scan()
    #expect(result.apps.first?.homepage == "https://github.com/jwhijazi/vNotes")
}

@Test("Brew info JSON parses to the formula description")
func brewInfoParsing() {
    let json = #"{"formulae":[{"name":"openssl@4","desc":"Cryptography and SSL/TLS Toolkit","homepage":"https://example.com"}]}"#
    #expect(ManagerCommands.parseBrewInfoDescription(Data(json.utf8)) == "Cryptography and SSL/TLS Toolkit")
    // Brew descriptions with inline Markdown render as plain text (S-055).
    let markdownDesc = #"{"formulae":[{"name":"x","desc":"A **fast** `tool`"}]}"#
    #expect(ManagerCommands.parseBrewInfoDescription(Data(markdownDesc.utf8)) == "A fast tool")
    #expect(ManagerCommands.parseBrewInfo(Data(json.utf8)).homepage == "https://example.com")
    #expect(ManagerCommands.parseBrewInfoDescription(Data(#"{"formulae":[{"name":"x"}]}"#.utf8)) == nil)
    #expect(ManagerCommands.brewInfoCommand(brew: "/opt/homebrew/bin/brew", formula: "hello").arguments
        == ["info", "--json=v2", "hello"])
    // Runtime dependencies ride along (S-043), taps stripped.
    let withDeps = #"{"formulae":[{"name":"ada-url","desc":"URL parser","versions":{"stable":"4.2.0"},"outdated":true,"pinned":true,"installed":[{"installed_on_request":false,"runtime_dependencies":[{"full_name":"homebrew/core/fmt","version":"12.2.1"},{"full_name":"simdutf","version":"9.5.0"}]}]}]}"#
    let parsedInfo = ManagerCommands.parseBrewInfo(Data(withDeps.utf8))
    #expect(parsedInfo.dependencies.map(\.name) == ["fmt", "simdutf"])
    #expect(parsedInfo.dependencies.first?.version == "12.2.1")
    // Status rides along too (S-044).
    #expect(parsedInfo.outdated == true)
    #expect(parsedInfo.latestVersion == "4.2.0")
    #expect(parsedInfo.pinned == true)
    #expect(parsedInfo.installedOnRequest == false)
    // Cask documents read from `casks` (S-043).
    let caskDoc = #"{"casks":[{"token":"alt-tab","desc":"Enable Windows-like alt-tab","homepage":"https://alt-tab.app"}]}"#
    #expect(ManagerCommands.parseBrewInfo(Data(caskDoc.utf8)).desc == "Enable Windows-like alt-tab")
    #expect(ManagerCommands.brewInfoCommand(brew: "/opt/homebrew/bin/brew", formula: "alt-tab", isCask: true).arguments
        == ["info", "--json=v2", "--cask", "alt-tab"])
}

@Test("npm manifest yields license and repository; GitHub releases link builds (S-046)")
func npmLicenseRepository() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write("pkg/package.json",
             #"{"name":"demo","version":"1.0.0","license":"MIT","repository":{"type":"git","url":"git+https://github.com/acme/demo.git"}}"#)
    let folder = fx.url("pkg")
    #expect(FolderScanner.npmLicense(packageFolder: folder) == "MIT")
    #expect(FolderScanner.npmRepository(packageFolder: folder) == "https://github.com/acme/demo")
    #expect(FolderScanner.releaseNotesURL(repository: "https://github.com/acme/demo")
        == "https://github.com/acme/demo/releases")
    #expect(FolderScanner.releaseNotesURL(repository: "https://example.com/demo") == nil)
    fx.write("pkg2/package.json", #"{"name":"demo2","version":"1.0.0","license":{"type":"Apache-2.0"},"repository":"git@github.com:acme/demo2.git"}"#)
    #expect(FolderScanner.npmLicense(packageFolder: fx.url("pkg2")) == "Apache-2.0")
    #expect(FolderScanner.npmRepository(packageFolder: fx.url("pkg2")) == "https://github.com/acme/demo2")
}

@Test("Plain-text summaries strip inline Markdown, keep literal text (S-055)")
func plainTextSummaries() {
    #expect(SummaryExtractor.plainText("**Bold** and *italic* and `code` and __strong__ and _em_ and ~~gone~~.")
        == "Bold and italic and code and strong and em and gone.")
    #expect(SummaryExtractor.plainText("See [the docs](https://example.com/docs) for <strong>details</strong>.")
        == "See the docs for details.")
    #expect(SummaryExtractor.plainText("***Both*** markers unwrap.") == "Both markers unwrap.")
    #expect(SummaryExtractor.plainText("The snake_case_name and a lone * star stay.")
        == "The snake_case_name and a lone * star stay.")
    #expect(SummaryExtractor.plainText("**unclosed stays") == "**unclosed stays")
    #expect(SummaryExtractor.firstMeaningfulParagraph(in: "# T\n\nA **fast** parser for `things`.\n")
        == "A fast parser for things.")
}
