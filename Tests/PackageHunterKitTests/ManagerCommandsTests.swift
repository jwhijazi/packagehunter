import Foundation
@testable import PackageHunterKit
import Testing

@Test("Update and remove commands name exactly one package")
func managerCommandShapes() {
    let update = ManagerCommands.npmUpdate(npm: "/fnm/bin/npm", package: "uuid")
    #expect(update.executable == "/fnm/bin/npm")
    #expect(update.arguments == ["install", "-g", "uuid@latest"])
    #expect(update.displayString == "/fnm/bin/npm install -g uuid@latest")

    let remove = ManagerCommands.npmRemove(npm: "/fnm/bin/npm", package: "@scope/tool")
    #expect(remove.arguments == ["uninstall", "-g", "@scope/tool"])
}

@Test("resolveNPM prefers the sibling npm, then fnm installs")
func resolveNPM() throws {
    let fx = Fixture()
    defer { fx.cleanup() }
    let fm = FileManager.default
    func mkExecutable(_ relative: String) {
        let url = fx.write(relative, "x", executable: true)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    mkExecutable(".local/share/fnm/node-versions/v20.0.0/installation/bin/npm")
    mkExecutable(".local/share/fnm/node-versions/v22.0.0/installation/bin/npm")
    mkExecutable("some/bin/npm")

    // Sibling in the package's own bin folder wins.
    #expect(ManagerCommands.resolveNPM(home: fx.root, sourceFolder: fx.url("some/bin").path) == fx.url("some/bin/npm").path)
    // Without a sibling, the newest fnm install wins.
    #expect(ManagerCommands.resolveNPM(home: fx.root, sourceFolder: fx.url("elsewhere/bin").path)?
        .hasSuffix("node-versions/v22.0.0/installation/bin/npm") == true)
    // And with nothing installed it declines rather than guessing PATH.
    let empty = Fixture()
    defer { empty.cleanup() }
    #expect(ManagerCommands.resolveNPM(home: empty.root, sourceFolder: empty.url("bin").path) == "/opt/homebrew/bin/npm"
        || ManagerCommands.resolveNPM(home: empty.root, sourceFolder: empty.url("bin").path) == nil)
}

@Test("packageFolder derives the package dir from a nested path, scoped included")
func packageFolderDerivation() {
    #expect(ManagerCommands.packageFolder(forPath: "/x/lib/node_modules/uuid/dist/bin/uuid") == "/x/lib/node_modules/uuid")
    #expect(ManagerCommands.packageFolder(forPath: "/x/lib/node_modules/@scope/tool/cli.js") == "/x/lib/node_modules/@scope/tool")
    #expect(ManagerCommands.packageFolder(forPath: "/opt/homebrew/bin/git") == nil)
}

@Test("Flattening a tree yields every name at every depth")
func flattenNames() {
    let tree = [DependencyNode(name: "a", version: "1", installed: true, children: [
        DependencyNode(name: "b", version: "1", installed: true, children: [
            DependencyNode(name: "c", version: "1", installed: false),
        ]),
        DependencyNode(name: "b", version: "2", installed: true),
    ])]
    #expect(flattenDependencyNames(tree) == ["a", "b", "c"])
}

@Test("Used By finds dependents transitively, sorted, excluding itself")
func usedByAnalyzer() {
    let entries: [(name: String, dependencyNames: Set<String>)] = [
        ("a", ["b", "c"]),
        ("b", ["c"]),
        ("c", []),
        ("d", ["x"]),
    ]
    #expect(dependentNames(of: "c", among: entries) == ["a", "b"])
    #expect(dependentNames(of: "a", among: entries) == [])
    #expect(dependentNames(of: "missing", among: entries) == [])
}

@Test("Brew commands name exactly one formula; uses output parses to names")
func brewCommands() {
    #expect(ManagerCommands.brewUpdate(brew: "/opt/homebrew/bin/brew", formula: "hello").arguments == ["upgrade", "hello"])
    #expect(ManagerCommands.brewRemove(brew: "/opt/homebrew/bin/brew", formula: "openssl@4").arguments == ["uninstall", "openssl@4"])
    #expect(ManagerCommands.brewUses(brew: "/opt/homebrew/bin/brew", formula: "git").arguments == ["uses", "--installed", "git"])
    #expect(ManagerCommands.parseBrewUses("node\nrepomix\n") == ["node", "repomix"])
    #expect(ManagerCommands.parseBrewUses("wget git\nwget\n") == ["git", "wget"])
    #expect(ManagerCommands.parseBrewUses("") == [])
    // Casks and the installed list (S-043).
    #expect(ManagerCommands.brewUpdate(brew: "/opt/homebrew/bin/brew", formula: "alt-tab", isCask: true).arguments
        == ["upgrade", "--cask", "alt-tab"])
    #expect(ManagerCommands.brewRemove(brew: "/opt/homebrew/bin/brew", formula: "alt-tab", isCask: true).arguments
        == ["uninstall", "--cask", "alt-tab"])
    #expect(ManagerCommands.brewInstalledCommand(brew: "/opt/homebrew/bin/brew").arguments
        == ["info", "--json=v2", "--installed"])
}

@Test("brew info --installed parses to packages: formulae, deps, cask artifacts (S-043)")
func brewInstalledParsing() {
    let json = #"{"formulae":[{"name":"ada-url","desc":"URL parser","homepage":"https://ada-url.com","versions":{"stable":"4.2.0"},"linked_keg":"4.1.1_1","outdated":true,"pinned":true,"installed":[{"version":"4.1.1_1","installed_on_request":false,"sbom":"/opt/homebrew/Cellar/ada-url/4.1.1_1/sbom.spdx.json","runtime_dependencies":[{"full_name":"fmt","version":"12.2.1"}]}]}],"casks":[{"token":"alt-tab","desc":"AltTab","homepage":"https://alt-tab.app","version":"11.11.0","installed":"11.10.0","outdated":true,"artifacts":[{"app":["AltTab.app"],"target":"/Applications/AltTab.app"},{"binary":["/opt/homebrew/bin/alttab"]}]}]}"#
    let packages = ManagerCommands.parseBrewInstalled(Data(json.utf8))
    #expect(packages.count == 2)
    #expect(packages[0].name == "ada-url")
    #expect(packages[0].isCask == false)
    #expect(packages[0].version == "4.1.1_1")
    #expect(packages[0].cellarPath == "/opt/homebrew/Cellar/ada-url/4.1.1_1")
    #expect(packages[0].dependencies.map(\.name) == ["fmt"])
    // Status (S-044): outdated carries the stable latest; pinned and
    // installed-on-request come straight from brew's flags.
    #expect(packages[0].outdated == true)
    #expect(packages[0].latestVersion == "4.2.0")
    #expect(packages[0].pinned == true)
    #expect(packages[0].installedOnRequest == false)
    #expect(packages[1].name == "alt-tab")
    #expect(packages[1].isCask == true)
    #expect(packages[1].artifactPaths == ["/Applications/AltTab.app"])
    #expect(packages[1].executablePaths == ["/opt/homebrew/bin/alttab"])
    #expect(packages[1].latestVersion == "11.11.0")
    #expect(packages[1].pinned == false)
    #expect(packages[1].installedOnRequest == true)
    #expect(ManagerCommands.parseBrewInstalled(Data("{}".utf8)).isEmpty)
    #expect(ManagerCommands.parseBrewInstalled(Data("junk".utf8)).isEmpty)
}

@Test("resolveBrew prefers the sibling brew in the app's bin folder")
func resolveBrew() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write("prefix/bin/brew", "x", executable: true)
    #expect(ManagerCommands.resolveBrew(home: fx.root, sourceFolder: fx.url("prefix/bin").path) == fx.url("prefix/bin/brew").path)
}

@Test("Process runner really runs a command and captures its output")
func processRunner() async throws {
    let runner = ProcessCommandRunner()
    let output = try await runner.run(ManagerCommand(executable: "/bin/echo", arguments: ["hello", "world"]))
    #expect(output.exitCode == 0)
    #expect(output.stdout.contains("hello world"))
    #expect(output.lastLines.contains("hello world"))
}

@Test("Process runner drains output larger than the pipe buffer without deadlocking (S-043)")
func processRunnerLargeOutput() async throws {
    // ~200 KB of stdout: reading only after exit would hang forever,
    // as `brew info --json=v2 --installed` once did in a real scan.
    let runner = ProcessCommandRunner()
    let output = try await runner.run(ManagerCommand(
        executable: "/usr/bin/python3",
        arguments: ["-c", "import sys; sys.stdout.write('x' * 200000)"]))
    #expect(output.exitCode == 0)
    #expect(output.stdout.count == 200000)
}

@Test("brew installed details: license, tap, caveats, install time, services (S-046)")
func brewInstalledDetails() {
    let json = #"{"formulae":[{"name":"hello","desc":"GNU hello","homepage":"https://gnu.org","license":"GPL-3.0-or-later","tap":"homebrew/core","caveats":"Prints a greeting.","versions":{"stable":"2.12.3"},"linked_keg":"2.12.3","installed":[{"version":"2.12.3","time":1795000000,"installed_on_request":false,"runtime_dependencies":[]}]}],"casks":[{"token":"alt-tab","version":"11.11.0","installed":"11.11.0","installed_time":1797055740,"tap":"homebrew/cask","caveats":"Needs Accessibility permission.","artifacts":[]}]}"#
    let services = ManagerCommands.parseBrewServices(Data(#"[{"name":"hello","status":"started"}]"#.utf8))
    #expect(services == ["hello": "started"])
    let packages = ManagerCommands.parseBrewInstalled(Data(json.utf8), services: services)
    #expect(packages.count == 2)
    #expect(packages[0].license == "GPL-3.0-or-later")
    #expect(packages[0].tap == "homebrew/core")
    #expect(packages[0].caveats == "Prints a greeting.")
    #expect(packages[0].installedAt == Date(timeIntervalSince1970: 1_795_000_000))
    #expect(packages[0].service == "started")
    #expect(packages[1].tap == "homebrew/cask")
    #expect(packages[1].caveats == "Needs Accessibility permission.")
    #expect(packages[1].installedAt == Date(timeIntervalSince1970: 1_797_055_740))
    #expect(packages[1].license.isEmpty)
    #expect(ManagerCommands.parseBrewServices(Data("[]".utf8)).isEmpty)
    #expect(ManagerCommands.brewServicesCommand(brew: "/opt/homebrew/bin/brew").arguments
        == ["services", "list", "--json"])
}

@Test("brew info parses license, tap, caveats, and install time (S-046)")
func brewInfoDetails() {
    let json = #"{"formulae":[{"name":"hello","desc":"GNU hello","license":"GPL-3.0-or-later","tap":"homebrew/core","caveats":"  Prints a greeting.  ","installed":[{"time":1795000000,"installed_on_request":true}]}]}"#
    let parsed = ManagerCommands.parseBrewInfo(Data(json.utf8))
    #expect(parsed.license == "GPL-3.0-or-later")
    #expect(parsed.tap == "homebrew/core")
    #expect(parsed.caveats == "Prints a greeting.")
    #expect(parsed.installedAt == Date(timeIntervalSince1970: 1_795_000_000))
}

@Test("Brew pin and unpin name exactly one package, casks take --cask (S-047)")
func brewPinCommands() {
    #expect(ManagerCommands.brewPin(brew: "/opt/homebrew/bin/brew", formula: "hello").arguments == ["pin", "hello"])
    #expect(ManagerCommands.brewUnpin(brew: "/opt/homebrew/bin/brew", formula: "openssl@4").arguments == ["unpin", "openssl@4"])
    #expect(ManagerCommands.brewPin(brew: "/opt/homebrew/bin/brew", formula: "alt-tab", isCask: true).arguments
        == ["pin", "--cask", "alt-tab"])
    #expect(ManagerCommands.brewUnpin(brew: "/opt/homebrew/bin/brew", formula: "alt-tab", isCask: true).arguments
        == ["unpin", "--cask", "alt-tab"])
}

private final class StreamBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = ""
    func append(_ chunk: String) { lock.withLock { stored += chunk } }
    var value: String { lock.withLock { stored } }
}

@Test("Process runner streams output before the command finishes (S-047)")
func processRunnerStreaming() async throws {
    let box = StreamBox()
    let runner = ProcessCommandRunner()
    let output = try await runner.run(ManagerCommand(
        executable: "/usr/bin/python3",
        arguments: ["-c", "import sys,time; print('first', flush=True); time.sleep(0.2); print('second', flush=True)"])
    ) { chunk in
        box.append(chunk)
    }
    #expect(output.exitCode == 0)
    #expect(box.value.contains("first") && box.value.contains("second"))
    #expect(output.stdout.contains("first") && output.stdout.contains("second"))
}

@Test("Bun commands name exactly one global package; resolveBun prefers sibling (S-052)")
func bunCommands() {
    #expect(ManagerCommands.bunUpdate(bun: "/Users/test/.bun/bin/bun", package: "cowsay").arguments
        == ["add", "-g", "cowsay@latest"])
    #expect(ManagerCommands.bunRemove(bun: "/Users/test/.bun/bin/bun", package: "@scope/tool").arguments
        == ["remove", "-g", "@scope/tool"])
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write("prefix/bin/bun", "x", executable: true)
    #expect(ManagerCommands.resolveBun(home: fx.root, sourceFolder: fx.url("prefix/bin").path)
        == fx.url("prefix/bin/bun").path)
    #expect(AppKind.bun.label == "Bun")
}
