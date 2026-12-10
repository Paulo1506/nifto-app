<p align="center">
  <img src="Resources/Icons/AppIcon.svg" alt="Nifto icon" width="128" height="128">
</p>

<h1 align="center">Nifto</h1>

<p align="center"><strong>A modular menu bar toolbox for macOS.</strong></p>

A native, local app (no account, no telemetry) that groups small utilities behind a single menu bar icon. Each utility is a **module** you turn on or off. A module that is off loads nothing and asks for no permission.

> **Status:** early development. No release yet.

**Why this project:** Nifto is a personal project. I build it to learn Swift and SwiftUI, and to have a macOS app that covers what I need every day. The code is public so anyone can read it, build it and use it; it is not open to contributions for now.

<p align="center">
  <img src=".github/images/homebrew.png" alt="The Homebrew module: the package list with each state (updates first) on the left, and on the right the details of the selected line, here Homebrew itself with its updates, maintenance and health" width="760">
</p>

## Features

| Module | What it does | Permission |
|---|---|---|
| Homebrew | List, update, clean, search, install and remove packages | None |

Each new module is added here once it is available.

## Requirements

- Apple Silicon Mac
- macOS 26 Tahoe or later. Nifto follows current macOS: every Apple Silicon Mac can run it.

## Install

*Not available yet.* Planned options:

- Download the signed `.dmg` from [GitHub Releases](https://github.com/Paulo1506/nifto-app/releases)
- Homebrew: `brew install --cask nifto`

### Build from source

Requires Swift 6.2 or later: Xcode 26, or its Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/Paulo1506/nifto-app.git
cd nifto-app
./build.sh          # release build -> build/Nifto.app
./build.sh --run    # build and launch
swift test          # run the unit tests
```

`build.sh` signs with your first "Apple Development" certificate if you have one, so macOS keeps permissions between builds; otherwise it signs ad-hoc.

## Permissions

Nifto only asks for a permission when you turn on a module that needs it, and explains why first. You can review or revoke them anytime in **System Settings › Privacy & Security**.

## Privacy

Nifto runs entirely on your Mac. No account, no analytics, no network calls except those a module makes on your behalf (for example Homebrew downloading packages).

## Uninstall

1. Quit Nifto from its menu bar icon.
2. Delete `Nifto.app` from `/Applications`.
3. Optionally remove its settings, data and permissions:

```sh
defaults delete io.github.paulo1506.nifto
rm -rf ~/Library/Application\ Support/io.github.paulo1506.nifto
tccutil reset All io.github.paulo1506.nifto
```

## Languages

English (primary) and French.

## Development

The same checks run on every commit (Git hook) and on GitHub (CI):

```sh
brew install swiftlint                                   # linter (swift-format comes with Swift)
git config core.hooksPath .githooks                      # enable the Git hooks (checks, commit messages), once per clone
swift format format --in-place --recursive Sources Tests Package.swift   # fix formatting
swiftlint lint                                           # code quality and project rules
swift test                                               # unit tests
./scripts/make-icons.sh                                  # after editing Resources/Icons/*.svg
```

What changed: [`CHANGELOG.md`](CHANGELOG.md).

Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/), for example `feat(homebrew): show the size of each installed package`. Types, scopes and rules: [`CONTRIBUTING.md`](CONTRIBUTING.md).

## Contributing

The project is not open to contributions yet. Bug reports and ideas are welcome as [issues](https://github.com/Paulo1506/nifto-app/issues).
To report a security problem, see [`SECURITY.md`](SECURITY.md): never in a public issue.
How commits are written and checked: [`CONTRIBUTING.md`](CONTRIBUTING.md).

## License

Copyright (C) 2026 Paulo1506

Nifto is free software, licensed under the **GNU General Public License v3.0 or later** (`GPL-3.0-or-later`). See [`LICENSE`](LICENSE).

The GPL covers the code and files, but not the right to use the Nifto name, logo or bundle ID to identify another app. These are additional terms under section 7 of the GPL: see [`TRADEMARKS.md`](TRADEMARKS.md).
