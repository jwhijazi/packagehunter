import Foundation
@testable import PackageHunterKit
import Testing

@Test("uv receipts parse for registry and path installs (S-061)")
func uvReceiptParsing() {
    // Shapes captured live from uv 0.13.1 (temporary tools, since removed).
    let registry = """
    [tool]
    requirements = [{ name = "ruff" }]
    entrypoints = [
        { name = "ruff", install-path = "/Users/x/.local/bin/ruff", from = "ruff" },
    ]
    """
    let receipt = UvTools.parseReceipt(text: registry)
    #expect(receipt?.name == "ruff")
    #expect(receipt?.entrypoints.first?.installPath == "/Users/x/.local/bin/ruff")

    let pathInstall = """
    [tool]
    requirements = [{ name = "ph-tool", directory = "/tmp/ph-uv-test" }]
    entrypoints = [
        { name = "ph-tool", install-path = "/Users/x/.local/bin/ph-tool", from = "ph-tool" },
    ]
    """
    #expect(UvTools.parseReceipt(text: pathInstall)?.name == "ph-tool")
    #expect(UvTools.parseReceipt(text: "[tool]\n") == nil)
}

@Test("dist-info METADATA yields the matching tool's fields (S-061)")
func uvMetadataParsing() {
    let metadata = """
    Metadata-Version: 2.4
    Name: ruff
    Version: 0.14.0
    Summary: An extremely fast Python **linter**
    Home-page: https://github.com/astral-sh/ruff
    License: MIT
    Project-URL: Repository, https://github.com/astral-sh/ruff
    """
    let parsed = UvTools.parseMetadata(text: metadata, matching: "ruff")
    #expect(parsed.version == "0.14.0")
    #expect(parsed.summary == "An extremely fast Python linter")
    #expect(parsed.homepage == "https://github.com/astral-sh/ruff")
    #expect(parsed.license == "MIT")
    #expect(parsed.repository == "https://github.com/astral-sh/ruff")
    // A dependency's METADATA never matches the tool's name.
    let dep = UvTools.parseMetadata(text: metadata, matching: "some-dep")
    #expect(dep.version.isEmpty)
}

@Test("uv tools group by venv; interpreters dedupe and fold bin links (S-061)")
func pythonScanning() {
    let fx = Fixture()
    defer { fx.cleanup() }
    // uv tool: receipt + venv METADATA (a dep dist-info alongside).
    fx.write(".local/share/uv/tools/ruff/uv-receipt.toml", """
    [tool]
    requirements = [{ name = "ruff" }]
    entrypoints = [
        { name = "ruff", install-path = "\(fx.url(".local/bin/ruff").path)", from = "ruff" },
    ]
    """)
    fx.write(".local/share/uv/tools/ruff/lib/python3.15/site-packages/aaa_dep-1.0.dist-info/METADATA",
             "Metadata-Version: 2.4\nName: aaa-dep\nVersion: 1.0\n")
    fx.write(".local/share/uv/tools/ruff/lib/python3.15/site-packages/ruff-0.14.0.dist-info/METADATA", """
    Metadata-Version: 2.4
    Name: ruff
    Version: 0.14.0
    Summary: An extremely fast Python linter
    Home-page: https://github.com/astral-sh/ruff
    License: MIT
    Project-URL: Repository, https://github.com/astral-sh/ruff
    """)
    fx.write(".local/share/uv/tools/ruff/bin/ruff", "binary", executable: true)
    fx.link(".local/bin/ruff", to: fx.url(".local/share/uv/tools/ruff/bin/ruff").path)
    // uv-managed CPython with an alias symlink dir + a bin link.
    fx.mkdir(".local/share/uv/python/cpython-3.15.0-macos-aarch64-none/bin")
    fx.write(".local/share/uv/python/cpython-3.15.0-macos-aarch64-none/bin/python3.15", "binary", executable: true)
    fx.write(".local/share/uv/python/cpython-3.15.0-macos-aarch64-none/bin/python3", "binary", executable: true)
    fx.link(".local/share/uv/python/cpython-3.15-macos-aarch64-none",
            to: fx.url(".local/share/uv/python/cpython-3.15.0-macos-aarch64-none").path)
    fx.link(".local/bin/python3.15",
            to: fx.url(".local/share/uv/python/cpython-3.15.0-macos-aarch64-none/bin/python3.15").path)
    // pyenv interpreter.
    fx.write(".pyenv/versions/3.12.4/bin/python3.12", "binary", executable: true)

    let result = FolderScanner(folders: [
        ScanFolder(url: fx.url(".local/bin")),
        ScanFolder(url: fx.url(".local/share/uv/tools"), isUvToolRoot: true),
        ScanFolder(url: fx.url(".local/share/uv/python"), isPythonRoot: true),
        ScanFolder(url: fx.url(".pyenv/versions"), isPythonRoot: true),
    ]).scan()

    let ruff = result.apps.first { $0.name == "ruff" }
    #expect(ruff?.kind == .python)
    #expect(ruff?.version == "0.14.0")
    #expect(ruff?.formula == "ruff")
    #expect(ruff?.path == fx.url(".local/share/uv/tools/ruff").path)
    #expect(ruff?.entryType == .packageFolder)
    #expect(ruff?.executablePaths.count == 1 && ruff?.executablePaths.first?.hasSuffix(".local/bin/ruff") == true)
    #expect(ruff?.summary == "An extremely fast Python linter")
    #expect(ruff?.repositoryURL == "https://github.com/astral-sh/ruff")

    let uvPython = result.apps.first { $0.name == "Python 3.15.0" }
    #expect(uvPython?.kind == .python)
    #expect(uvPython?.version == "3.15.0")
    #expect(uvPython?.path == fx.url(".local/share/uv/python/cpython-3.15.0-macos-aarch64-none").path)
    #expect(uvPython?.formula.isEmpty == true)
    #expect(result.apps.filter { $0.version == "3.15.0" }.count == 1)
    #expect(result.apps.first { $0.name == "Python 3.12.4" }?.sourceFolder.hasSuffix(".pyenv/versions") == true)
    // The ~/.local/bin/python3.15 link folded into the uv install row.
    #expect(result.apps.contains { $0.path.hasSuffix(".local/bin/python3.15") } == false)
    #expect(result.apps.filter { $0.kind == .python }.count == 3)
}

@Test("uv commands name exactly one tool; resolveUv prefers sibling (S-061)")
func uvCommands() {
    #expect(ManagerCommands.uvToolUpgrade(uv: "/Users/test/.local/bin/uv", package: "ruff").arguments
        == ["tool", "upgrade", "ruff"])
    #expect(ManagerCommands.uvToolRemove(uv: "/Users/test/.local/bin/uv", package: "ruff").arguments
        == ["tool", "uninstall", "ruff"])
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write(".local/bin/uv", "x", executable: true)
    #expect(ManagerCommands.resolveUv(home: fx.root, sourceFolder: fx.url(".local/bin").path)
        == fx.url(".local/bin/uv").path)
    #expect(ManagerCommands.resolveUv(home: fx.root, sourceFolder: fx.url("elsewhere").path)
        == fx.url(".local/bin/uv").path)
    #expect(AppKind.python.label == "Python")
}

@Test("PyPI documents yield info.version (S-061)")
func pypiLatest() {
    let doc = #"{"info":{"name":"ruff","version":"0.15.0"}}"#
    #expect(LatestVersionParser.latestStable(from: Data(doc.utf8)) == "0.15.0")
}
