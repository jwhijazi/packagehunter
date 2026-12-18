import Foundation
@testable import PackageHunterKit
import Testing

@Test("Node version parses out of fnm, nvm, and Cellar paths (S-057)")
func nodeVersionFromPath() {
    #expect(NodeRuntime.version(fromNodePath: "/Users/x/.local/share/fnm/node-versions/v22.22.3/installation/bin/node") == "22.22.3")
    #expect(NodeRuntime.version(fromNodePath: "/Users/x/.nvm/versions/node/v20.11.1/bin/node") == "20.11.1")
    #expect(NodeRuntime.version(fromNodePath: "/opt/homebrew/Cellar/node/26.13.1_4/bin/node") == "26.13.1")
    #expect(NodeRuntime.version(fromNodePath: "/usr/local/bin/node") == nil)
    #expect(NodeRuntime.version(fromNodePath: "/opt/homebrew/bin/npm") == nil)
}

@Test("Active Node is the sibling node in the bin folder (S-057)")
func activeNodeVersion() {
    let fx = Fixture()
    defer { fx.cleanup() }
    fx.write("node-versions/v22.22.3/installation/bin/node", "binary", executable: true)
    let binFolder = fx.url("node-versions/v22.22.3/installation/bin").path
    #expect(NodeRuntime.activeVersion(commandFolder: binFolder) == "22.22.3")
    #expect(NodeRuntime.activeVersion(commandFolder: fx.url("node-versions").path) == nil)
    #expect(NodeRuntime.activeVersion(commandFolder: fx.url("missing").path) == nil)
}

@Test("Engines ranges evaluate against a Node version (S-057)")
func nodeRequirementEvaluation() {
    // The node clause is extracted from multi-engine requirements.
    #expect(NodeRuntime.nodeRequirement(in: "node >=18, npm >=9") == ">=18")
    #expect(NodeRuntime.nodeRequirement(in: "npm >=9") == nil)
    #expect(NodeRuntime.nodeRequirement(in: "node ^18.18.0 || ^20.9.0 || >=21.1.0")
        == "^18.18.0 || ^20.9.0 || >=21.1.0")

    #expect(NodeRuntime.satisfies(requirement: "node >=18", nodeVersion: "22.22.3") == true)
    #expect(NodeRuntime.satisfies(requirement: "node >=18", nodeVersion: "16.20.0") == false)
    #expect(NodeRuntime.satisfies(requirement: "node ^18.18.0 || ^20.9.0 || >=21.1.0", nodeVersion: "22.22.3") == true)
    #expect(NodeRuntime.satisfies(requirement: "node ^18.18.0 || ^20.9.0 || >=21.1.0", nodeVersion: "20.9.0") == true)
    #expect(NodeRuntime.satisfies(requirement: "node ^18.18.0 || ^20.9.0 || >=21.1.0", nodeVersion: "19.9.0") == false)
    #expect(NodeRuntime.satisfies(requirement: "node ^18.18.0 || ^20.9.0 || >=21.1.0", nodeVersion: "20.0.0") == false)
    #expect(NodeRuntime.satisfies(requirement: ">=18 <20", nodeVersion: "19.1.0") == true)
    #expect(NodeRuntime.satisfies(requirement: ">=18 <20", nodeVersion: "20.0.0") == false)
    #expect(NodeRuntime.satisfies(requirement: "~18.2.0", nodeVersion: "18.2.9") == true)
    #expect(NodeRuntime.satisfies(requirement: "~18.2.0", nodeVersion: "18.3.0") == false)
    #expect(NodeRuntime.satisfies(requirement: "18", nodeVersion: "18.5.0") == true)
    #expect(NodeRuntime.satisfies(requirement: "18", nodeVersion: "19.0.0") == false)
    #expect(NodeRuntime.satisfies(requirement: "20.x", nodeVersion: "20.11.1") == true)
    #expect(NodeRuntime.satisfies(requirement: ">=18", nodeVersion: "not-a-version") == nil)
    #expect(NodeRuntime.satisfies(requirement: ">= banana", nodeVersion: "20.0.0") == nil)
}
