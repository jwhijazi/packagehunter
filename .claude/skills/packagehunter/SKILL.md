---
name: packagehunter
description: Drive the PackageHunter app on this Mac from the shell with the `packagehunter` command: list, search, inspect, and locate installed npm, shell, Swift, and Homebrew packages. Use when the user asks what is installed, where a command lives, its version or dependencies, or whether an update exists, or names PackageHunter.
---

# PackageHunter

`packagehunter` runs commands in the PackageHunter app. Changes show in its window at once.
If the app is closed, the command opens it in the background.

## Rules

- Always add `--json` and read the JSON. Exit 0 is ok; otherwise read
  `error.code` and `error.message`, and do what the message says.
- Find ids with `packagehunter packages list` or `search`. An id is 8 characters.
- This CLI is read-only plus `open` (window steering). It never updates or
  removes packages; those happen in the app's window with confirmations.
- To try something without real data, add `APP_STORE=/tmp/packagehunter-test.store`
  in front of the command.

## Main commands

| Command | Does |
| --- | --- |
| `packagehunter status --json` | Is the app running, what is open, counts by kind |
| `packagehunter packages list [--kind npm] [--limit N] --json` | List discovered packages |
| `packagehunter search <text> --json` | Search, best matches first |
| `packagehunter packages show <id> --json` | One package in full (size, deps, source folder) |
| `packagehunter path <id>` | Print the package's path, bare, for shell use |
| `packagehunter open <page-or-id>` | Show a page, or select a package, in the window |

Everything else: `packagehunter help`, and `packagehunter help <command>` for its options.
Top-level `list`, `search`, and `path` alias the `packages` forms.
