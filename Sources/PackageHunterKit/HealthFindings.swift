import Foundation

/// The three health findings over a scan: dead symlink targets,
/// commands shadowed by duplicates, and installed packages that no
/// discovered command maps to (library formulae, bin-less globals).
public enum HealthFindings {
    /// Symlink apps whose target no longer exists.
    public static func brokenLinks(among apps: [ScannedApp]) -> [ScannedApp] {
        apps.filter {
            $0.entryType == .symlink && !$0.symlinkTarget.isEmpty
                && !FileManager.default.fileExists(atPath: $0.symlinkTarget)
        }
    }

    /// Names discovered from more than one path, sorted by name. Which
    /// copy a shell runs depends on PATH order, which a Finder-launched
    /// app cannot know — the finding only reports the overlap.
    public static func shadowedCommands(among apps: [ScannedApp]) -> [(name: String, apps: [ScannedApp])] {
        Dictionary(grouping: apps, by: \.name)
            .map { name, group -> (name: String, apps: [ScannedApp]) in
                var seen = Set<String>()
                let deduped = group.filter { seen.insert($0.path).inserted }
                    .sorted { $0.path < $1.path }
                return (name, deduped)
            }
            .filter { $0.apps.count > 1 }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Package directories under the known prefixes that no discovered
    /// app maps to: Homebrew Cellar formula versions beside each bin
    /// folder, and top-level global `node_modules` packages beside
    /// each npm bin folder. `discoveredPackageFolders` holds the
    /// Cellar/package dirs the scan already found commands for.
    public static func unlinkedPackagePaths(knownFolders: [ScanFolder], discoveredPackageFolders: Set<String>) -> [String] {
        let fm = FileManager.default
        func canonical(_ path: String) -> String {
            URL(filePath: path).resolvingSymlinksInPath().standardizedFileURL.path
        }
        let discovered = Set(discoveredPackageFolders.map(canonical))
        var result: [String] = []
        var seen = Set<String>()

        func contents(of url: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil))?
                .sorted { $0.path < $1.path } ?? []
        }
        func consider(_ url: URL) {
            let key = canonical(url.path)
            guard !discovered.contains(key), seen.insert(key).inserted else { return }
            result.append(url.path)
        }

        for folder in knownFolders where !folder.isSwiftBin && !folder.isRustBin
            && !folder.isPythonRoot && !folder.isUvToolRoot {
            let prefix = folder.url.deletingLastPathComponent()
            // Homebrew: <prefix>/Cellar/<formula>/<version>
            let cellar = prefix.appending(path: "Cellar", directoryHint: .isDirectory)
            if fm.fileExists(atPath: cellar.path) {
                for formula in contents(of: cellar) {
                    for version in contents(of: formula) {
                        consider(version)
                    }
                }
            }
            // npm globals: <prefix>/lib/node_modules/<package>
            let nodeModules = prefix.appending(path: "lib/node_modules", directoryHint: .isDirectory)
            if fm.fileExists(atPath: nodeModules.path) {
                for entry in contents(of: nodeModules) {
                    if entry.lastPathComponent.hasPrefix("@") {
                        for scoped in contents(of: entry) {
                            consider(scoped)
                        }
                    } else {
                        consider(entry)
                    }
                }
            }
        }
        return result.sorted()
    }
}
