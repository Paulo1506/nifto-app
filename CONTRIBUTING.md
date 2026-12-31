# Contributing

The project is not open to code contributions yet. Bug reports and ideas are welcome as [issues](https://github.com/Paulo1506/nifto-app/issues).
To report a security problem, see [`SECURITY.md`](SECURITY.md): never in a public issue.

This page describes how the history is written, for the maintainer today and for contributors later.

## Setup, once per clone

```sh
git config core.hooksPath .githooks         # pre-commit checks and commit message check
git config commit.template .gitmessage      # optional: format reminder in the editor
```

## Commit messages

Commit messages follow [Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/).

```
type(scope): subject

Optional body: what changed and why, after one blank line.

Optional footers, for example:
Refs: #12
BREAKING CHANGE: what breaks and how to adapt
```

- **Scope** is optional: `docs: fix a typo` is fine.
- **Breaking change:** add `!` before `:` (`feat(homebrew)!: ...`) and explain it in a `BREAKING CHANGE:` footer.
- **Subject:** English, imperative mood (`add`, not `added` or `adds`), lowercase first letter, no period at the end.
- **First line:** 72 characters at most, plain ASCII.
- Messages written by git itself pass unchanged: `Merge ...`, `Revert "..."`, `fixup! ...`, `squash! ...`, `amend! ...`.

Examples:

```
feat(homebrew): show the size of each installed package
fix(ui): keep the table selection after a refresh
docs: explain how to enable the git hooks
refactor(core)!: make CommandRunner throw on a non-zero exit code
```

### Types

| Type | Use it for | Changelog section |
|---|---|---|
| `feat` | a new feature for users | Added (or Changed) |
| `fix` | a bug fix for users | Fixed |
| `refactor` | a code change that neither fixes a bug nor adds a feature | none |
| `perf` | faster or lighter, same behavior | Changed |
| `test` | tests only | none |
| `docs` | documentation only | none |
| `build` | build script, `Package.swift`, `Info.plist`, signing | none, unless users notice |
| `ci` | GitHub Actions workflow and Git hooks | none |
| `chore` | anything else that ships nothing (tooling, housekeeping) | none |
| `style` | formatting only, no behavior change | none |
| `revert` | undo an earlier commit | depends on what is undone |

A `feat` or `fix` that removes something goes under Removed; a security fix under Security.

### Scopes

| Scope | Covers |
|---|---|
| `homebrew` | Homebrew module (`Sources/Nifto/Modules/Homebrew`, `Sources/NiftoCore/Brew`) |
| `launcher` | Launcher module (`Sources/Nifto/Modules/Launcher`, `Sources/NiftoCore/Launcher`) |
| `window-layout` | Window Layout module (`Sources/Nifto/Modules/WindowLayout`, `Sources/NiftoCore/WindowLayout`) |
| `screenshot` | Screenshot module (`Sources/Nifto/Modules/Screenshot`, `Sources/NiftoCore/Screenshot`) |
| `volume` | Sound module (`Sources/Nifto/Modules/Volume`, `Sources/NiftoCore/Volume`) |
| `core` | `NiftoCore`: logic without UI (command runner, permissions model) |
| `app` | app lifecycle, menu bar, windows, module registry (`Nifto/App`, `Nifto/Modules`) |
| `ui` | shared views and visual design (`Sources/Nifto/Views`) |
| `settings` | settings window and stored preferences |
| `permissions` | permission checks and the permissions panel (`Sources/Nifto/Permissions`) |
| `l10n` | translations (`Resources/*.lproj`) |
| `build` | `build.sh`, `Package.swift`, `Info.plist`, signing |
| `ci` | CI workflow, Git hooks, repository scripts |
| `deps` | dependencies and tool versions |
| `docs` | README, CHANGELOG and other docs |

Each new module gets its own scope, added before its first commit.

### Where it is checked

- **The list lives in one place:** the top of [`scripts/check-commit-message.sh`](scripts/check-commit-message.sh). To add a type or scope, edit it there, then update the tables above and `.gitmessage` (`scripts/test-commit-message.sh` fails if they differ).
- **On your machine:** the `.githooks/commit-msg` hook refuses a message that does not follow the format, and says why. Skip it once, in an emergency: `git commit --no-verify`.
- **On GitHub:** CI checks every commit of a push or pull request with the same script. Fix a refused message with `git rebase -i` (reword).
- See every rule with `scripts/check-commit-message.sh --help`. Run the checker tests with `scripts/test-commit-message.sh`.
