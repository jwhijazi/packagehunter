# Changelog

## 1.0.1 — December 21, 2026

### Fixes
- Removing a package now rescans only the source folder it came from
  instead of the whole Mac, so the row disappears quickly and other apps
  are left untouched. Batch removal rescans the source folders of every
  removed package.
- Fixed the one-line installer's launch step.

## 1.0.0 — December 19, 2026

First public release: a native macOS package manager that discovers and
maintains everything installed on your Mac in one window.

### Discovery
- npm and Bun global packages, grouped by install (fnm vs Homebrew stays
  separate), with sibling-Node runtime checks
- Homebrew formulae and casks from one `brew info` pass, with dependencies,
  pins, caveats, and services
- Rust cargo binaries with crate metadata and update checks
- Python `uv` tools (managed) and uv/pyenv/mise/asdf interpreters (discovered)
- Swift packages (git update/remove) and Swift binaries, shell commands,
  and GUI apps

### Maintenance
- Registry update checking (npm, crates.io, PyPI, Homebrew) with
  major/minor/patch badges and a consolidated Update All flow
- Safe removal: exact-command confirmations, dependents warnings, and
  Core protection — foundation tools can never be removed from the app
- Health page (broken links, shadowed commands, unlinked packages) and
  Storage grouped by source

### Ask AI
- Grounded explanations from PackageHunter's own data, with verdict cards
  for "is it safe to remove?" / "should I update?" clamped by deterministic
  safety rules in code (Core and depended-on packages are never removable;
  incomplete data is "unsure")
- Resizable panel (drag its leading edge; width remembered), read-only
  tools only, real release notes for update questions
- Providers: Apple Intelligence on-device, OpenAI, Anthropic, OpenRouter,
  Grok, Mistral, Gemini, Ollama, LM Studio, and custom OpenAI-compatible
  endpoints — API keys in the Keychain, off by default

### Platform
- Native SwiftUI on macOS 26+: accent picker, light/dark/system appearance,
  list and table views, command palette (⌘K), Quick Search (⌥⌘F)
- `packagehunter` CLI and MCP/agent interface for scripts and coding agents
- Ad-hoc signed DMG (Gatekeeper first-launch note in the README);
  notarization planned
