<!-- Title: a Conventional Commits header, e.g. "feat(homebrew): pin and unpin packages". See CONTRIBUTING.md. -->

## What and why

<!-- What changes for the user, and why. Link the issue: "Closes #12". -->

## How it was checked

- [ ] `swift format lint --strict --recursive Sources Tests Package.swift BuildTools/Package.swift`
- [ ] `scripts/swiftlint.sh lint --strict`
- [ ] `swift build --build-tests` (no warnings) and `swift test`
- [ ] Change to `build.sh`, `Package.swift` or `Resources/`: `./build.sh` succeeds
- [ ] A test reproduces the bug before the fix (for a fix)
- [ ] Interface change: tested in the app built with `./build.sh --run`, screenshot of the Nifto window below

## Project rules

- [ ] No user-facing string hard-coded: English key + French in `Resources/fr.lproj/Localizable.strings`
- [ ] Pure logic in `NiftoCore`, with tests
- [ ] `CHANGELOG.md` updated under `[Unreleased]` (user-visible change)

## Screenshots

<!-- Only the Nifto window, for interface changes. -->
