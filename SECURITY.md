# Security policy

## Supported versions

Nifto has no release yet. Until 1.0, only the latest release (or the `main` branch) gets security fixes.

## Reporting a vulnerability

**Do not open a public issue.** Report it privately through GitHub:
[Security › Report a vulnerability](https://github.com/Paulo1506/nifto-app/security/advisories/new).

Please include:

- what an attacker could do, and under which conditions;
- steps to reproduce, or a proof of concept;
- the Nifto and macOS versions.

You will get an answer within 14 days. Once a fix is released, the report is published as a
GitHub security advisory, crediting you unless you prefer otherwise.

## What is in scope

Nifto runs commands on your Mac and will ask for sensitive permissions (Accessibility,
Screen Recording, audio capture). Reports about these are especially welcome, for example:

- running a command or argument the user did not choose (injection into `brew` calls);
- a module using a permission it does not need, or while it is turned off;
- data leaving the Mac (Nifto makes no network calls of its own).

Vulnerabilities in Homebrew itself should be reported to [Homebrew](https://github.com/Homebrew/brew/security/policy).
