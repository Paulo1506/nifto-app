# Changelog

All notable changes to Nifto are listed here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

Work in progress towards v0.1 (Homebrew module).

### Added

- App icon and menu bar mark: an N inside a ring of modules, one of them lit.
- Menu bar app with a main window and a settings window. No Dock icon unless a window is open.
- Modules that can be turned on and off. A module that is off loads nothing and asks for no permission. Upcoming modules are listed as Soon or Later.
- A module that needs a missing tool shows as unavailable, with a link to get it (Homebrew), and starts once the tool is installed.
- Homebrew module, on one scrolling screen:
  - Homebrew's version, when it was last updated, and one **Update Homebrew** button (`brew update`, then the list of updates).
  - **Packages:** installed formulae and casks with their state, updates first; filter All / Updates; upgrade one, a selection or all (with confirmation).
  - **Search** in the toolbar (⌘F): filters installed packages and lists the ones not installed, to install in one click.
  - **Uninstall** one or several packages: the confirmation shows their size and warns, by name, when other installed packages need them.
  - **Maintenance:** one Clean Up removes old versions, the cache and unused dependencies, after a confirmation that lists them.
  - **Health:** `brew doctor`, with its result in a sentence.
  - Live command output, with clear messages for known failures (password needed, package required by others).
  - **Stop** the running command, like Ctrl+C in Terminal, after a question that says what may be left half done (an app being replaced may be missing until the next upgrade).
- Permissions panel, showing which module needs which macOS permission.
- English and French.

[Unreleased]: https://github.com/Paulo1506/nifto-app/commits/main
