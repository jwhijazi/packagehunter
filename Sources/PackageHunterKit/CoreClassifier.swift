import Foundation

/// Decides whether a found app is a **Core** app: a foundation tool
/// (package manager, runtime, version manager, shell, VCS) that other
/// apps and the toolchain rely on. Core apps may be updated through
/// their manager, but PackageHunter must never offer to remove them.
///
/// A name alone never makes an app Core — a personal script called
/// `git` in `~/bin` is not protected. The name must be a foundation
/// name *and* the app must live in a manager-owned location (a
/// Homebrew prefix, a version-manager install, a Cellar target…).
/// Erring toward protection is the safe direction: a wrongly-Core app
/// merely can't be removed from here.
public enum CoreClassifier {
    public static func isCore(name: String, kind: AppKind, sourceFolder: String, symlinkTarget: String) -> Bool {
        let lower = name.lowercased()
        // Versioned formulae (`openssl@4`, `python@3.15`) stay Core
        // under their base name (S-043 makes the formula the row name).
        let base = lower.split(separator: "@").first.map(String.init) ?? lower
        guard foundationNames.contains(base) || isPythonName(lower) else { return false }
        return isManagerOwned(sourceFolder: sourceFolder, symlinkTarget: symlinkTarget)
    }

    static let foundationNames: Set<String> = [
        // Package managers and runtimes everything else installs with.
        "brew", "node", "npm", "corepack", "yarn", "pnpm", "bun", "deno",
        // Version managers and toolchains.
        "fnm", "mise", "asdf", "volta", "rustup", "cargo", "uv", "uvx",
        // rustup proxies living in ~/.cargo/bin (S-060)
        "rustc", "rustdoc", "rustfmt", "clippy-driver", "cargo-clippy",
        "cargo-fmt", "cargo-miri", "rust-gdb", "rust-gdbgui", "rust-lldb",
        "rls", "rust-analyzer",
        // The VCS and toolchain other tools shell out to.
        "git", "swift",
        // Shells.
        "zsh", "bash", "fish",
        // The library half the Homebrew tools link against.
        "openssl", "python", "python3",
    ]

    static func isPythonName(_ lower: String) -> Bool {
        guard lower.hasPrefix("python3.") else { return false }
        return lower.dropFirst("python3.".count).allSatisfy(\.isNumber)
    }

    static func isManagerOwned(sourceFolder: String, symlinkTarget: String) -> Bool {
        if sourceFolder.hasPrefix("/opt/homebrew/") { return true }
        if sourceFolder.hasSuffix("/homebrew/bin") || sourceFolder.hasSuffix("/homebrew/sbin") { return true }
        if sourceFolder == "/usr/local/bin" { return true }
        if sourceFolder.contains("node-versions/") { return true }
        if sourceFolder.contains("/.volta/") || sourceFolder.contains("/.bun/")
            || sourceFolder.contains("/.npm-global") || sourceFolder.contains("/.local/share/mise/") { return true }
        if sourceFolder.hasSuffix(".swiftpm/bin") { return true }
        if sourceFolder.hasSuffix(".cargo/bin") { return true }
        if symlinkTarget.contains("/Cellar/") { return true }
        if symlinkTarget.contains("node-versions/") { return true }
        if symlinkTarget.contains("/.local/share/uv/") { return true }
        return false
    }
}
