import Foundation
import PackageHunterKit
import SwiftData

/// Everything an agent or script can do with PackageHunter from the
/// terminal (S-038). Each `run` is on the main actor with the app's
/// model, like a button in the window; the canonical names are
/// `<noun> <verb>` and `list`/`search`/`path` are top-level aliases.
enum AgentCommands {
    static let all: [AgentCommand] = [
        AgentCommand(name: "status", summary: "Show whether the app runs, the open page, and package counts.",
                     example: "packagehunter status --json", readOnly: true) { _, model in
            let all = try allApps(in: model)
            var byKind: [String: Int] = [:]
            for app in all { byKind[app.appKind.rawValue, default: 0] += 1 }
            let selected = all.first { $0.uuid == model.selection }
            var result: JSONObject = ["running": true, "page": model.sidebar?.rawValue ?? "none",
                                      "packages": all.count, "byKind": byKind,
                                      "scanning": model.isScanning, "checkingUpdates": model.isCheckingUpdates,
                                      "customFolders": model.customFolders]
            result["selection"] = selected?.agentID8 ?? NSNull()
            return result
        },
        listCommand(named: "packages list"),
        searchCommand(named: "packages search"),
        AgentCommand(name: "packages show", summary: "Show one package in full.",
                     params: [.init(name: "id", required: true, positional: true, help: "the package's id (first 8 uuid characters are enough) or exact name")],
                     example: "packagehunter packages show 3f2a9c1e --json", readOnly: true) { args, model in
            try findPackage(try args.required("id"), in: model).agentJSONFull
        },
        pathCommand(named: "packages path"),
        listCommand(named: "list"),
        searchCommand(named: "search"),
        pathCommand(named: "path"),
        AgentCommand(name: "open", summary: "Show a sidebar page, or select a package, in the window.",
                     params: [.init(name: "target", required: true, positional: true,
                                    help: "a page (\(SidebarItem.allCases.map(\.rawValue).joined(separator: ", "))) or a package id/name")],
                     example: "packagehunter open npm", readOnly: true) { args, model in
            let target = try args.required("target")
            if let page = SidebarItem(rawValue: target) {
                model.sidebar = page
                model.onQuickSearchOpenMain?()
                return ["page": page.rawValue]
            }
            let app = try findPackage(target, in: model)
            model.openQuickSearchResult(app)
            return app.agentJSON
        },
    ]

    // MARK: - Shared implementations

    private static func listCommand(named name: String) -> AgentCommand {
        AgentCommand(name: name, summary: "List discovered packages.",
                     params: [.init(name: "kind", help: "only this kind: npm, bun, rust, python, shell, swift, brew, app, swiftPackage"),
                              .init(name: "starred", kind: .boolean, help: "only starred packages"),
                              .init(name: "search", help: "only packages whose name or path contains this text"),
                              .init(name: "limit", kind: .integer, help: "at most this many (default 50)"),
                              .init(name: "offset", kind: .integer, help: "skip this many, for the next page")],
                     example: "packagehunter \(name) --kind npm --limit 10 --json", readOnly: true) { args, model in
            var packages = try allApps(in: model)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            if let kindText = args.string("kind") {
                guard let kind = AppKind(rawValue: kindText) else {
                    throw AgentError.usage("no kind \"\(kindText)\". Kinds: \(AppKind.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                // Cask bundles are kind brew but list on the Apps
                // page too (S-043) — mirror the window's filter.
                packages = packages.filter {
                    $0.appKind == kind
                        || (kind == .app && $0.isCask && $0.entryKind == .appBundle)
                }
            }
            if try args.bool("starred") == true { packages = packages.filter(\.isStarred) }
            if let text = args.string("search") {
                packages = packages.filter {
                    $0.name.localizedStandardContains(text) || $0.path.localizedStandardContains(text)
                }
            }
            let limit = try args.int("limit", default: 50)
            let offset = try args.int("offset", default: 0)
            let page = packages.dropFirst(offset).prefix(limit)
            var result: JSONObject = ["packages": page.map(\.agentJSON), "total": packages.count]
            if offset + page.count < packages.count { result["nextOffset"] = offset + page.count }
            return result
        }
    }

    private static func searchCommand(named name: String) -> AgentCommand {
        AgentCommand(name: name, summary: "Search packages, best matches first (like quick search).",
                     params: [.init(name: "query", required: true, positional: true, help: "text to match against names and paths"),
                              .init(name: "limit", kind: .integer, help: "at most this many (default 8)")],
                     example: "packagehunter \(name) uuid --json", readOnly: true) { args, model in
            let query = try args.required("query")
            let limit = try args.int("limit", default: 8)
            let ranked = model.quickSearchResults(query: query, among: try allApps(in: model), limit: 10_000)
            return ["packages": ranked.prefix(limit).map(\.agentJSON), "total": ranked.count]
        }
    }

    private static func pathCommand(named name: String) -> AgentCommand {
        AgentCommand(name: name, summary: "Print a package's path, bare, for shell substitution.",
                     params: [.init(name: "id", required: true, positional: true, help: "the package's id (first 8 uuid characters are enough) or exact name")],
                     example: "packagehunter \(name) uuid", readOnly: true) { args, model in
            try findPackage(try args.required("id"), in: model).path
        }
    }

    private static func allApps(in model: AppModel) throws -> [DiscoveredApp] {
        try model.container.mainContext.fetch(FetchDescriptor<DiscoveredApp>())
    }

    /// A package by id prefix, else by exact name. Ambiguity is a
    /// usage error that says how to resolve it.
    static func findPackage(_ ref: String, in model: AppModel) throws -> DiscoveredApp {
        let all = try allApps(in: model)
        let needle = ref.lowercased().replacingOccurrences(of: "-", with: "")
        let byID = all.filter { $0.agentID.hasPrefix(needle) }
        if byID.count == 1 { return byID[0] }
        if byID.count > 1 {
            throw AgentError.usage("\(byID.count) packages start with \(ref). Give more characters, or run `packagehunter packages list`")
        }
        let byName = all.filter { $0.name == ref }
        if byName.count == 1 { return byName[0] }
        if byName.count > 1 {
            throw AgentError.usage("\(byName.count) packages are named \(ref). Give an id from `packagehunter packages list`")
        }
        throw AgentError.notFound("no package with id or name \(ref). Run `packagehunter packages list`")
    }
}

extension DiscoveredApp {
    /// A stable id for agents: lowercase, without dashes.
    var agentID: String { uuid.uuidString.lowercased().replacingOccurrences(of: "-", with: "") }
    var agentID8: String { String(agentID.prefix(8)) }

    /// The fields lists and searches return: enough to act next.
    var agentJSON: JSONObject {
        ["id": agentID8, "name": name, "kind": appKind.rawValue, "version": version,
         "path": path, "core": isCore, "starred": isStarred, "updateAvailable": updateAvailable]
    }

    /// Everything `show` returns, including direct dependencies only
    /// (full trees stay in the window; agents get names + counts).
    var agentJSONFull: JSONObject {
        var json = agentJSON
        json["sourceFolder"] = sourceFolder
        json["entryType"] = entryKind.rawValue
        json["sizeBytes"] = sizeBytes
        json["latestVersion"] = latestVersion
        json["symlinkTarget"] = symlinkTarget
        json["runtimeRequirement"] = runtimeRequirement
        json["summary"] = summary
        json["homepage"] = homepage
        json["formula"] = formula
        json["isCask"] = isCask
        json["executables"] = executablePaths.map { ($0 as NSString).lastPathComponent }
        json["isGitRepo"] = isGitRepo
        json["dependencies"] = dependencyTree.map(\.name)
        json["dependencyCount"] = dependencyNames.count
        return json
    }
}
