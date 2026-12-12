#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Runs the SwiftLint pinned in BuildTools/Package.swift (SwiftLintPlugins, exact version),
# so the pre-commit hook, a manual run and CI all lint with the same rules. A SwiftLint
# from Homebrew is never used: it follows the latest release.
#
# Usage: scripts/swiftlint.sh <swiftlint arguments>, paths relative to the repository
# root, for example:
#   scripts/swiftlint.sh lint --strict
#
# The binary comes from the package's binary target, whose checksum SwiftPM verifies.
# It is called directly rather than through `swift package plugin swiftlint`: the
# command plugin asks for write access to the package even when it only lints.

set -euo pipefail
cd "$(dirname "$0")/.."

# Fetches the pinned version on a new clone or after Package.resolved changed;
# a fraction of a second when nothing changed. Its progress is shown only when it fails.
# From a Git hook, Git exports GIT_DIR, GIT_INDEX_FILE and others: the git that SwiftPM
# runs to check out the package would read and write Nifto's repository and index, and the
# checkout or the commit fails. Clearing them is what `git help githooks` advises before
# running Git on another repository.
# shellcheck disable=SC2046 # one word per variable name
if ! log=$(unset $(git rev-parse --local-env-vars) &&
    swift package --package-path BuildTools resolve 2>&1); then
    printf '%s\n' "$log" >&2
    printf 'Could not fetch the pinned SwiftLint (BuildTools): see above.\n' >&2
    exit 1
fi

binary=BuildTools/.build/artifacts/swiftlintplugins/SwiftLintBinary/SwiftLintBinary.artifactbundle/macos/swiftlint
if [[ ! -x $binary ]]; then
    printf 'SwiftLint not found at %s: has the package layout changed?\n' "$binary" >&2
    exit 1
fi
exec "$binary" "$@"
