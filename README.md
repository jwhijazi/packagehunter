<p align="center">
  <img src="docs/images/icon.png" width="128" alt="PackageHunter icon">
</p>

<h1 align="center">PackageHunter</h1>

<p align="center">
  <strong>Every package on your Mac, in one place — update it, remove it, or ask AI about it.</strong>
</p>

<p align="center">
  <a href="https://github.com/jwhijazi/packagehunter/releases/latest"><img src="https://img.shields.io/github/v/release/jwhijazi/packagehunter" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-lightgrey" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/100%25-native%20SwiftUI-blue" alt="Native SwiftUI">
</p>

<p align="center">
  <a href="https://ko-fi.com/jwhijazi"><img src="https://storage.ko-fi.com/cdn/kofi2.png?v=3" height="36" alt="Buy Me a Coffee at ko-fi.com"></a>
</p>

<p align="center">
  <img src="docs/images/hero.png" width="900" alt="PackageHunter window showing every discovered package">
</p>

Your Mac is full of software that Finder’s Applications folder never shows: global npm and Bun packages, Homebrew formulae, Rust binaries in `~/.cargo/bin`, Python tools installed by `uv`, Swift checkouts, and shell commands scattered across a dozen bin folders. PackageHunter discovers **all of it**, explains what each thing is, where it lives, how big it is, and what depends on it — then lets you **update or remove it safely**, with every destructive action confirmed by showing the exact command and files involved.

And when you’re not sure whether something is safe to touch, **Ask AI** explains it from facts PackageHunter already knows — and the app, not the model, makes the final call.

## Why PackageHunter?

Every other tool sees one silo. `brew` sees Homebrew. `npm ls -g` sees npm. Nothing assembles the whole picture — and nothing lets you maintain all of it from one window:

| Source | Discovered | Update | Remove |
|---|:---:|:---:|:---:|
| npm (global) | ✓ | ✓ cross-major | ✓ |
| Bun (global) | ✓ | ✓ | ✓ |
| Homebrew formulae & casks | ✓ | ✓ (+ pin/unpin) | ✓ |
| Rust (cargo binaries) | ✓ | ✓ | ✓ |
| Python (`uv` tools) | ✓ | ✓ | ✓ |
| Swift packages | ✓ | ✓ (`git pull`) | ✓ (folder) |
| Python interpreters (uv/pyenv/mise/asdf) | ✓ | — | — |
| Swift binaries, shell commands, GUI apps | ✓ | — | casks via Homebrew |

**No other app manages all of these in one place — and none of them pairs that with an AI assistant that can tell you *“Is it safe to remove?”* and *“Should I update?”* grounded in your actual dependency graph.**

## ✨ Ask AI — the assistant that explains, while the app decides

![Ask AI panel with a verdict card](docs/images/ask-ai.png)

Press **⌥⌘I** (or the sparkles toolbar button) to open the resizable Ask AI panel for the selected package:

- **Grounded answers.** Every question is answered from a context PackageHunter builds from its own data — name, source, version, latest version, size, license, runtime requirements, dependents, dependencies, duplicates — with your home folder redacted to `~`. A “What’s shared” button shows the exact JSON before it’s sent anywhere.
- **Verdict cards.** For *“Is it safe to remove?”* and *“Should I update?”* you get a structured verdict — **keep**, **safe to remove**, **update recommended**, **update with caution**, **skip update**, or **unsure** — with what-it-does, what would break, confidence, and source links (homepage, real fetched release notes).
- **Deterministic safety.** The rules live in code, not in a prompt: core/protected packages can **never** be marked safe to remove, anything with dependents is never removable, and incomplete data means **unsure**. If the model disagrees with PackageHunter’s data, PackageHunter wins.
- **It can only suggest.** The AI never executes anything. Its Update/Remove buttons press the app’s normal buttons — including the confirmation dialog naming the exact command and files.
- **Your provider, your key, off by default.** Apple Intelligence on-device (macOS 26+), OpenAI, Anthropic, OpenRouter, Grok, Mistral, Gemini, Ollama, LM Studio, or any custom OpenAI-compatible endpoint. API keys live in your Keychain. Local providers send nothing off your Mac.

## 🛡️ Safe by design

- **Core protection.** Foundation tools (`brew`, `node`, `npm`, `uv`, rustup proxies…) are marked Core: updatable through their manager, **never removable** from PackageHunter.
- **No surprising deletes.** Every removal confirms first, listing the files and the packages that would break (`Used By` comes from PackageHunter’s own dependency data).
- **Real updates.** Update checks hit the real registries (npm, crates.io, PyPI, Homebrew). Updates cross major versions reliably (`npm install -g pkg@latest`, not `npm update -g`).
- **Nothing executes feeds.** Package descriptions and release notes are treated as untrusted text — delimited, never obeyed as instructions.

## 🔎 Find anything, understand everything

- **Search that thinks in scopes** — ⌘F with All / Installed / Outdated / Favorites scopes, filters, grouping by source or tap, and a ⌘K command palette.
- **Detail pages that explain**: version and bump type (major/minor/patch), latest version and when it was checked, homepage and release-notes links, license, tap, install date, installed executables, runtime verdicts (“Requires Node ✓ Node 22.22.3”), and clickable dependency trees.
- **Health page** — broken symlinks, shadowed commands (the same tool linked from two bin folders), and installed packages with no command.
- **Storage page** — where your disk actually went, grouped by source.
- **Quick Search (⌥⌘F)** — a floating palette from the menu bar, without switching apps.
- **Automation-ready** — a `packagehunter` CLI (`status`, `packages list/show`, `search`, `path`, `open`) and an MCP/agent interface, so scripts and coding agents can query the same inventory. Every action also has a menu item and a keyboard shortcut.

![Updates Available page](docs/images/updates.png)

![Storage page grouped by source](docs/images/storage.png)

## 📥 Install

**Requires macOS 26 (Tahoe) or later, Apple silicon.**

### Option A — Download the DMG

Grab the latest **`PackageHunter-1.0.1.dmg`** from [GitHub Releases](https://github.com/jwhijazi/packagehunter/releases/latest), open it, and drag PackageHunter into Applications.

### Option B — One shell command

```sh
curl -fsSL https://raw.githubusercontent.com/jwhijazi/packagehunter/main/install.sh | bash
```

This downloads the latest release, installs to `~/Applications`, clears quarantine (below), links the `packagehunter` CLI into `~/.local/bin`, and launches the app.

### First launch & the Gatekeeper note (please read)

PackageHunter is **ad-hoc signed** for now — it is *not yet notarized* with a paid Apple Developer ID. macOS will therefore warn on first launch (“PackageHunter cannot be opened…”). This is a signing-identity warning, not a malware verdict. To open it:

- **Right-click the app → Open → Open**, once; or
- run `xattr -dr com.apple.quarantine ~/Applications/PackageHunter.app` after the one-line install (the installer does this for you).

Why this is safe to do: the **entire source is MIT-licensed and auditable right here**, the app has **no accounts, no analytics, and no telemetry**, its database is a local SwiftData store on your Mac, and the only network traffic is package-registry update checks, release-notes fetches, and — only if you enable it — the AI provider you choose. You can also verify your download against the `.sha256` file published next to the DMG. Notarization is planned once a Developer ID is available; the app itself won’t change.

### Option C — Build from source

```sh
git clone https://github.com/jwhijazi/packagehunter.git
cd packagehunter
./build.sh        # builds, signs (Developer ID if present, else ad hoc),
                  # installs to ~/Applications, links the CLI
```

Requirements: a Mac with Xcode/Swift capable of the macOS 26 SDK. Run the tests with `swift test --scratch-path ~/Library/Developer/PackageHunter/test-build` and the app self-test with `tools/selftest.sh`.

## ❓ FAQ

**Is my data sent anywhere?**
No analytics, ever. PackageHunter scans fixed, known folders on your Mac (never your shell `PATH`) and stores everything locally. Network calls happen only for update checks and release notes, plus Ask AI *if you turn it on* — and then only the redacted context shown under “What’s shared.”

**Can Ask AI delete or update things by itself?**
No. It has read-only lookup tools and no execution ability. Suggestions appear as buttons that run PackageHunter’s normal confirmed flows.

**Why macOS 26 only?**
PackageHunter is built with the newest SDK and Liquid Glass design language, and its on-device AI provider (Apple Foundation Models) requires macOS 26. On-device AI is optional — every other provider works too — but the app itself targets 26+.

**Does it work on Intel Macs?**
The release DMG is built for Apple silicon. On Intel (and for the latest code), build from source with `./build.sh`.

**What if I have two `node`s / two `npm`s?**
That’s normal (e.g. fnm vs. Homebrew) — PackageHunter keeps them as separate installs and explains the difference, including which Node runs a given package.

## ❤️ Support PackageHunter

PackageHunter is free, open source (MIT), and built in spare time. If it saved you time — or helped you safely update or remove something you were afraid to touch — you can support development with a coffee:

<p align="center">
  <a href="https://ko-fi.com/jwhijazi"><img src="https://storage.ko-fi.com/cdn/kofi2.png?v=3" height="36" alt="Buy Me a Coffee at ko-fi.com"></a>
</p>

Support is always optional and never unlocks features: every version stays free and fully open source. It helps keep the project independent — and brings notarized builds one step closer. Thank you!

## 🗺️ Roadmap

Notarization with a Developer ID, a Homebrew cask for `brew install`, and more Ask AI surfaces (update briefings from real release notes, a cleanup advisor, natural-language search) — the provider/context foundation for all of them is already in place. Issues and ideas welcome.

## 📄 License

MIT — see [LICENSE](LICENSE). Copyright © 2026 jwhijazi.
