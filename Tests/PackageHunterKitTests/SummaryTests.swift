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
             #"{"name":"withdesc","version":"1.0.0","description":"Does useful things."}"#)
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

@Test("Brew info JSON parses to the formula description")
func brewInfoParsing() {
    let json = #"{"formulae":[{"name":"openssl@4","desc":"Cryptography and SSL/TLS Toolkit","homepage":"https://example.com"}]}"#
    #expect(ManagerCommands.parseBrewInfoDescription(Data(json.utf8)) == "Cryptography and SSL/TLS Toolkit")
    #expect(ManagerCommands.parseBrewInfoDescription(Data(#"{"formulae":[{"name":"x"}]}"#.utf8)) == nil)
    #expect(ManagerCommands.brewInfoCommand(brew: "/opt/homebrew/bin/brew", formula: "hello").arguments
        == ["info", "--json=v2", "hello"])
}
