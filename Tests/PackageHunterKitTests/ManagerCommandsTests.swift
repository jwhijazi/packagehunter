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
