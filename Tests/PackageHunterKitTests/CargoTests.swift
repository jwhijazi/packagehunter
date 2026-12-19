import Foundation
@testable import PackageHunterKit
import Testing

@Test("crates2.json and legacy crates.toml parse to installs (S-060)")
func cargoInstallRecords() {
    // Shape captured live from cargo 1.100 (temporary toolchain):
    // keys are "<name> <version> (<source>)", values carry bins.
    let json = #"{"installs":{"ripgrep 14.1.1 (registry+https://github.com/rust-lang/crates.io-index)":{"version_req":null,"bins":["rg"],"profile":"release"},"phcrate 0.2.0 (path+file:///tmp/phcrate)":{"bins":["phcrate","phtwo"]}}}"#
    let fromJSON = CargoInstalls.parseCrates2(Data(json.utf8))
    #expect(fromJSON?.count == 2)
    #expect(fromJSON?.first { $0.name == "ripgrep" }?.version == "14.1.1")
    #expect(fromJSON?.first { $0.name == "ripgrep" }?.source.hasPrefix("registry+") == true)
    #expect(fromJSON?.first { $0.name == "phcrate" }?.bins == ["phcrate", "phtwo"])

    let toml = """
    [v1]
    "ripgrep 14.1.1 (registry+https://github.com/rust-lang/crates.io-index)" = [
        "rg",
    ]
    "phcrate 0.1.0 (path+file:///tmp/phcrate)" = [
        "phcrate",
        "phtwo",
    ]
    """
    let fromTOML = CargoInstalls.parseCratesToml(toml)
    #expect(fromTOML.count == 2)
    #expect(fromTOML.first { $0.name == "phcrate" }?.bins == ["phcrate", "phtwo"])
    #expect(CargoInstalls.parseCrates2(Data(#"{"installs":{}}"#.utf8))?.isEmpty == true)
}

@Test("Cargo bins group by crate; proxies Core; manual bins stay plain (S-060)")
func cargoBinScanning() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write(".cargo/.crates2.json",
             #"{"installs":{"ripgrep 14.1.1 (registry+https://github.com/rust-lang/crates.io-index)":{"bins":["rg","rg2"]}}}"#)
    fx.write(".cargo/registry/src/index.crates.io-1a2b/ripgrep-14.1.1/Cargo.toml", """
    [package]
    name = "ripgrep"
    version = "14.1.1"
    description = "Recursively search **directories** for a regex pattern"
    homepage = "https://github.com/BurntSushi/ripgrep"
    license = "Unlicense OR MIT"
    repository = "https://github.com/BurntSushi/ripgrep"
    """)
    fx.write(".cargo/bin/rg", "binary", executable: true)
    fx.write(".cargo/bin/rg2", "binary", executable: true)
    fx.write(".cargo/bin/cargo", "proxy", executable: true)
    fx.write(".cargo/bin/manualtool", "binary", executable: true)

    let result = FolderScanner(folders: [
        ScanFolder(url: fx.url(".cargo/bin"), isRustBin: true),
    ]).scan()
    let byName = Dictionary(uniqueKeysWithValues: result.apps.map { ($0.name, $0) })

    let ripgrep = byName["ripgrep"]
    #expect(ripgrep?.kind == .rust)
    #expect(ripgrep?.version == "14.1.1")
    #expect(ripgrep?.formula == "ripgrep")
    #expect(ripgrep?.executablePaths.count == 2)
    #expect(ripgrep?.summary == "Recursively search directories for a regex pattern")
    #expect(ripgrep?.homepage == "https://github.com/BurntSushi/ripgrep")
    #expect(ripgrep?.license == "Unlicense OR MIT")
    #expect(ripgrep?.isCore == false)
    #expect(byName["cargo"]?.kind == .rust)
    #expect(byName["cargo"]?.isCore == true)
    #expect(byName["manualtool"]?.kind == .rust)
    #expect(byName["manualtool"]?.version == "—")
    #expect(byName["manualtool"]?.executablePaths.isEmpty == true)
    #expect(result.apps.filter { $0.kind == .rust }.count == 3)
}

@Test("Cargo commands name exactly one crate; resolveCargo prefers sibling (S-060)")
func cargoCommands() {
    #expect(ManagerCommands.cargoUpdate(cargo: "/Users/test/.cargo/bin/cargo", package: "ripgrep").arguments
        == ["install", "--force", "ripgrep"])
    #expect(ManagerCommands.cargoRemove(cargo: "/Users/test/.cargo/bin/cargo", package: "ripgrep").arguments
        == ["uninstall", "ripgrep"])
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write(".cargo/bin/cargo", "x", executable: true)
    #expect(ManagerCommands.resolveCargo(home: fx.root, sourceFolder: fx.url(".cargo/bin").path)
        == fx.url(".cargo/bin/cargo").path)
    #expect(ManagerCommands.resolveCargo(home: fx.root, sourceFolder: fx.url("elsewhere").path)
        == fx.url(".cargo/bin/cargo").path)
    #expect(AppKind.rust.label == "Rust")
}

@Test("crates.io documents yield max_stable_version (S-060)")
func cratesIoLatest() {
    let doc = #"{"crate":{"name":"ripgrep","max_stable_version":"16.0.0","max_version":"16.0.0"}}"#
    #expect(LatestVersionParser.latestStable(from: Data(doc.utf8)) == "16.0.0")
}
