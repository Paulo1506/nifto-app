#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Tests for scripts/swiftlint.sh run from a Git hook, where Git exports GIT_DIR and
# GIT_INDEX_FILE: the first run fetches SwiftLintPlugins with git, which must not
# read or write the repository being committed. Each case commits for real, in a
# throwaway repository whose pre-commit hook runs the script with an empty
# BuildTools/.build. Run from anywhere:
#   scripts/test-swiftlint.sh
# Exits 1 if any case fails. The download comes from SwiftPM's cache after the first run.

set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work=$(mktemp -d "${TMPDIR:-/tmp}/nifto-swiftlint-tests.XXXXXX")
trap 'rm -rf "$work"' EXIT

passed=0
failed=0

red() { printf '\033[31m%s\033[0m\n' "$*" >&2; }
step() { printf '\033[36m==> %s\033[0m\n' "$*"; }

# A repository with the script, the tools package and a hook that runs the script.
repo="$work/repo"
mkdir -p "$repo/scripts" "$repo/BuildTools" "$repo/.githooks"
cp "$root/scripts/swiftlint.sh" "$repo/scripts/"
cp "$root/BuildTools/Package.swift" "$root/BuildTools/Package.resolved" "$repo/BuildTools/"
printf '#!/bin/bash\nscripts/swiftlint.sh version\n' >"$repo/.githooks/pre-commit"
chmod +x "$repo/.githooks/pre-commit"
printf '.build/\n' >"$repo/.gitignore"
git -C "$repo" init -q
git -C "$repo" config user.name test
git -C "$repo" config user.email test@example.invalid
git -C "$repo" config core.hooksPath .githooks
printf 'one\n' >"$repo/file.txt"
git -C "$repo" add -A
git -C "$repo" -c core.hooksPath=/dev/null commit -qm "initial"

# change <checkout>: a change to commit.
change() { printf 'change\n' >>"$1/file.txt"; }

# expect_commit <description> <checkout> <git commit arguments...>
# The commit must succeed and leave nothing behind, from a hook that fetched SwiftLint
# into an empty .build.
expect_commit() {
    local description=$1 checkout=$2
    shift 2
    rm -rf "$checkout/BuildTools/.build"
    if git -C "$checkout" commit -q "$@" -m "$description" >"$work/output" 2>&1 &&
        [[ -z $(git -C "$checkout" status --porcelain) ]]; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        red "FAIL: $description"
        sed 's/^/    /' "$work/output" >&2
    fi
}

step "Commit from the hook, first run of the script"
change "$repo"
expect_commit "git commit -a in a clone" "$repo" -a
git -C "$repo" worktree add -q "$work/linked" -b linked
change "$work/linked"
expect_commit "git commit -a in a linked worktree" "$work/linked" -a
change "$work/linked"
expect_commit "git commit <path> in a linked worktree" "$work/linked" file.txt
change "$work/linked"
git -C "$work/linked" add file.txt
expect_commit "git add, then git commit in a linked worktree" "$work/linked"

printf '%d passed, %d failed\n' "$passed" "$failed"
((failed == 0))
