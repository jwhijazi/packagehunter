import Foundation
@testable import PackageHunterKit
import Testing

private func qsApp(_ name: String, path: String = "", starred: Bool = false) -> ScannedApp {
    ScannedApp(name: name, kind: .shell, path: path.isEmpty ? "/bin/\(name)" : path,
               sourceFolder: "/bin", entryType: .binary, isStarred: starred)
}

@Test("Ranking: prefix beats contains beats path; favorites lead their tier")
func quickSearchRanking() {
    let apps = [
        qsApp("typescript", path: "/opt/typescript/bin/tsc"),
        qsApp("ts-node", path: "/opt/ts-node/bin/ts-node"),
        qsApp("deno", path: "/opt/homebrew/bin/deno", starred: true),
        qsApp("node", path: "/opt/homebrew/bin/node", starred: true),
        qsApp("other", path: "/usr/local/ts-tools/other"),
    ]
    // "ts": ts-node wins by name prefix; typescript and other only
    // match by path (tier 2), ordered by name within the tier.
    let ts = QuickSearch.ranked(query: "ts", among: apps)
    #expect(ts.map(\.name) == ["ts-node", "other", "typescript"])
    // "ty": typescript wins by name prefix outright.
    #expect(QuickSearch.ranked(query: "ty", among: apps).first?.name == "typescript")

    let node = QuickSearch.ranked(query: "node", among: apps)
    #expect(node.first?.name == "node") // prefix + favorite

    let deno = QuickSearch.ranked(query: "deno", among: apps)
    #expect(deno.map(\.name) == ["deno"])
}

@Test("Empty query suggests favorites first; results cap at the limit")
func quickSearchEmptyAndLimit() {
    let apps = (0..<12).map { qsApp("app\($0)", starred: $0 == 11) }
    let suggestions = QuickSearch.ranked(query: "  ", among: apps)
    #expect(suggestions.count == 8)
    #expect(suggestions.first?.name == "app11")
    #expect(QuickSearch.ranked(query: "zzz", among: apps).isEmpty)
}
