#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Runs the SwiftLint pinned in Package.swift (SwiftLintPlugins, exact version), so the
# pre-commit hook, a manual run and CI all lint with the same rules. A SwiftLint from
# Homebrew is never used: it follows the latest release.
#
# Usage: scripts/swiftlint.sh <swiftlint arguments>, for example:
#   scripts/swiftlint.sh lint --strict
#
# The binary comes from the package's binary target, whose checksum SwiftPM verifies.
# It is called directly rather than through `swift package plugin swiftlint`: the
# command plugin asks for write access to the package even when it only lints.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

# Fetches the pinned version on a new clone or after Package.resolved changed;
# a fraction of a second when nothing changed.
# Its progress is shown only when it fails.
if ! log=$(swift package resolve 2>&1); then
    printf '%s\n' "$log" >&2
    exit 1
fi

exec .build/artifacts/swiftlintplugins/SwiftLintBinary/SwiftLintBinary.artifactbundle/macos/swiftlint "$@"
