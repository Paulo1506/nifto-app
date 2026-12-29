# Changelog

All notable changes to Nifto are listed here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

Work in progress towards v0.1 (Homebrew module).

### Added

- App icon and menu bar mark: an N inside a ring of modules, one of them lit.
- Menu bar app with a main window and a settings window, which reopens on the page last viewed. No Dock icon unless a window is open.
- Modules that can be turned on and off. A module that is off loads nothing and asks for no permission. Upcoming modules are listed as Soon or Later.
- A module that needs a missing tool shows as unavailable, with a link to get it (Homebrew), and starts once the tool is installed.
- Homebrew module, on one scrolling screen:
  - Homebrew's version, when it was last updated (an update that could not download the catalogue, e.g. offline, does not count; with `HOMEBREW_NO_INSTALL_FROM_API` set, there is no catalogue to date and the last `brew update` counts, even failed), and one **Update Homebrew** button (`brew update`, then the list of updates).
  - Homebrew: a failed update is shown under "Up to date as of", with details. The line also says when an automatic check runs or gives way to a command.
  - Homebrew: the overview says whether updates are checked automatically; the update count stays right after Terminal changes.
  - **Packages:** installed formulae and casks with their state, updates first; filter All / Updates; upgrade one, a selection or all (with confirmation). In the list, an update is an orange arrow (its name on hover), so the version has more room. The filter is no longer cut in French.
  - **Search** in the toolbar (File › Find a Package…, ⌘F): filters installed packages and lists the ones not installed, to install in one click.
    The search looks in names and descriptions (`brew search --desc`), to find a package by what it does.
    Long results end with "25 of 38" and Show More; installing or removing a package updates the search shown.
    A result Homebrew refuses to read (e.g. from an untrusted tap) shows its name only; the others keep their version and description.
  - **Uninstall** one or several packages: the confirmation shows their size and warns, by name, when other installed packages, casks included, need them. When Nifto could not check whether other packages need one, the confirmation says so instead of calling it safe. Uninstall removes only the packages its confirmation names: Homebrew alone also removes the dependencies nothing needs any more, without asking, and so does the cleanup that installing or upgrading runs when none ran for 30 days. Those go through Clean Up. Homebrew typed in Terminal keeps its own behaviour.
  - **Maintenance:** one Clean Up removes old versions, the cache and unused dependencies, after a confirmation that lists them, where you can also choose to delete every downloaded file in the cache. An unused dependency whose service is loaded or starts with the session shows its state on its line, and its service is stopped before it goes; one an administrator started stays loaded, and the confirmation gives the command to run in Terminal. A long confirmation scrolls, with its buttons always in view.
  - **Health:** `brew doctor`, with its result in a sentence.
  - When Homebrew cannot list the updates (e.g. a renamed formula must be migrated first), the rest still shows, and the message gives Homebrew's reason.
  - Live command output, with clear messages for known failures (password needed, package required by others).
  - **Stop** the running command, like Ctrl+C in Terminal, after a question that says what may be left half done (an app being replaced may be missing until the next upgrade).
  - **List and details side by side**: the package list on the left, the details of the selected package on the right (description, version, license, install date, size on disk, what it depends on, what uses it, install notes), with its actions. A Homebrew line at the top of the list shows the update, maintenance and health tools, and the command running now with Stop.
  - Apps that update themselves show their real version and the state "Updates itself", even when Homebrew's record lags behind the app's own updates.
  - **Pin** a package to keep its version: a checkbox in its details, or Pin / Unpin on a right click and for several selected packages. A pinned package is skipped by Upgrade All, and its details say which version it skips; for an app that updates itself, they say the pin only stops Homebrew.
  - **Services:** a Services filter lists the formulae that run in the background, each with its state (running, stopped, error, scheduled). A formula's details start, stop or restart its service, choose whether it starts with the session, and open its log; its context menu starts, stops or restarts it and opens its log, in a group of its own ("Start Service" for one row, "Start 2 Services" for several). A service in error shows in the Homebrew overview. Nifto reads the state back after each command and says when Homebrew left it unchanged.
  - Uninstalling a formula stops its service first: Homebrew alone would leave it running and starting with each session, out of sight. A service an administrator started is not controlled; Nifto gives the command to run in Terminal.
  - After an upgrade, a service still running the previous version says so, with Restart.
  - Installed packages that Homebrew refuses to read (e.g. from an untrusted tap, or renamed to a name that is not trusted) are listed in the Homebrew overview with Homebrew's reason, instead of missing silently.
  - **Sources:** a Sources line lists the sources added to Homebrew, with their number, and an orange dot when packages are hidden because their source is not trusted. The Sources table shows each source's trust and packages: open a source to see its formulae and casks, which are trusted, installed or hidden. Coming back to the window reads the sources again, and the packages too when a source or its trust changed in Terminal.
  - Add a source from the Sources table: its name, and its address when it is not on GitHub.
  - Trust a package or a source, or stop trusting it, from the Sources table: on a right click, or in the ⋯ menu for the selected row. A question first says what Homebrew will then do.
  - Trust a hidden package from the overview, right under the Homebrew section; Install says when it trusts a package.
  - Package details show their source: following it opens that source in the Sources table.
  - Remove a source, uninstalling its packages first: the − button or the ⋯ menu under the Sources table, a right click or the Delete key. The question lists the packages that go with it, and one that another package needs keeps the source.
  - Settings › Homebrew: optionally **check for updates once a day**; packages are never updated automatically. When `HOMEBREW_NO_AUTO_UPDATE` is set in a brew.env file, Nifto does not check, and the switch says so.
  - Settings › Homebrew: **send anonymous statistics to Homebrew** on or off (`brew analytics`), Homebrew's own setting, shared with brew in Terminal. When a `HOMEBREW_NO_ANALYTICS` variable keeps them off, the switch says so.
- Menu bar commands for the main window: File › Find a Package… (⌘F), View › Hide Sidebar (⌃⌘S) and Show / Hide Output.
- The Homebrew and Sources lines work from the keyboard: ↑ from the first package selects Sources, then Homebrew; ↓ goes back to the list.
- Quitting while a Homebrew command runs asks first when stopping it may leave something half done, then stops it like Ctrl+C and quits once Homebrew has cleaned up. Before, Homebrew kept running alone after Nifto quit and failed partway.
- Permissions panel, showing which module needs which macOS permission. Screen recording and system sounds are two permissions, each with its own state; system sounds read "Not verified yet" until a module has proved the permission.
- English and French.

[Unreleased]: https://github.com/Paulo1506/nifto-app/commits/main
