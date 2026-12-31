#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Tests for scripts/check-commit-message.sh: valid and invalid messages, then
# --range on a throwaway repository. Run from anywhere:
#   scripts/test-commit-message.sh
# Exits 1 if any case gives the wrong result.

set -euo pipefail

checker="$(cd "$(dirname "$0")" && pwd)/check-commit-message.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/nifto-commit-tests.XXXXXX")
trap 'rm -rf "$work"' EXIT

passed=0
failed=0

red() { printf '\033[31m%s\033[0m\n' "$*" >&2; }
step() { printf '\033[36m==> %s\033[0m\n' "$*"; }

# expect <pass|fail> <description> <message>
expect() {
    local wanted=$1 description=$2 got
    printf '%s' "$3" >"$work/message"
    if "$checker" "$work/message" >"$work/output" 2>&1; then got=pass; else got=fail; fi
    if [[ $got == "$wanted" ]]; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        red "FAIL: $description (expected $wanted, got $got)"
        sed 's/^/    /' "$work/output" >&2
    fi
}

step "Valid messages"
expect pass "type and scope" "feat(homebrew): show the size of each installed package"
expect pass "launcher scope" "feat(launcher): open the bar"
expect pass "window-layout scope" "feat(window-layout): add the module"
expect pass "screenshot scope" "feat(screenshot): add the module"
expect pass "volume scope" "feat(volume): add the sound module"
expect pass "no scope" "docs: explain how to enable the git hooks"
expect pass "breaking change with scope" "feat(homebrew)!: drop support for Homebrew 3"
expect pass "breaking change without scope" "refactor!: rename the module protocol"
expect pass "body and footers" "fix(ui): keep the table selection after a refresh

The selection was lost because rows were rebuilt with new identifiers.

Refs: #12
BREAKING CHANGE: none, kept for the test"
expect pass "revert type" "revert: undo the cache change"
expect pass "header of exactly 72 characters" "chore: $(printf 'x%.0s' {1..65})"
expect pass "Dependabot bump of a Swift package (versions dropped past 72 characters)" \
    "ci: bump github.com/simplydanny/swiftlintplugins in /BuildTools"
expect pass "subject starting with a digit" "fix(l10n): 2 missing French strings"
expect pass "comment lines ignored" "# Please enter the commit message
test(core): cover the UTF-8 chunk decoder
# Lines starting with '#' will be ignored"
expect pass "leading blank lines ignored" "

ci: cache the SwiftPM build folder"
expect pass "verbose scissors ignored" "build: sign with the local certificate

# ------------------------ >8 ------------------------
# Do not modify or remove the line above.
diff --git a/build.sh b/build.sh
Added Things.
"
expect pass "git merge" "Merge branch 'feature' into main"
expect pass "git merge pull request" "Merge pull request #3 from someone/branch"
expect pass "git revert" 'Revert "feat(homebrew): add search"'
expect pass "fixup" "fixup! feat(homebrew): add search"
expect pass "squash" "squash! feat(homebrew): add search"
expect pass "amend" "amend! feat(homebrew): add search"

step "Invalid messages"
expect fail "empty message" ""
expect fail "only comments" "# nothing here"
expect fail "no type" "add search to the Homebrew module"
expect fail "unknown type" "feature(homebrew): add search"
expect fail "uppercase type" "Feat(homebrew): add search"
expect fail "unknown scope" "feat(brew): add search"
expect fail "French scope" "feat(lanceur): open the bar"
expect fail "plural scope" "feat(screenshots): x"
expect fail "uppercase scope" "feat(Volume): x"
expect fail "sound scope" "feat(sound): x"
expect fail "underscore scope" "feat(window_layout): x"
expect fail "empty scope" "feat(): add search"
expect fail "two scopes" "feat(homebrew,ui): add search"
expect fail "no space after colon" "feat(homebrew):add search"
expect fail "two spaces after colon" "feat(homebrew):  add search"
expect fail "empty subject" "feat(homebrew): "
expect fail "uppercase subject" "feat(homebrew): Add search"
expect fail "trailing period" "feat(homebrew): add search."
expect fail "past tense" "fix(ui): fixed the table selection"
expect fail "third person" "feat: adds a search field"
expect fail "header of 73 characters" "chore: $(printf 'x%.0s' {1..66})"
expect fail "accents (French)" "fix(l10n): corrige la traduction du réglage"
expect fail "body without blank line" "fix(ui): keep the table selection
The selection was lost."
expect fail "lowercase merge is not git's" "merge branch 'feature'"

step "Range mode (throwaway repository)"
repo="$work/repo"
git init -q "$repo"
commit() {
    git -C "$repo" -c user.name=Test -c user.email=test@example.invalid \
        -c core.hooksPath=/dev/null commit -q --allow-empty -m "$1"
}
commit "feat(core): add the command runner"
commit "docs: describe the module protocol"
good=$(git -C "$repo" rev-parse HEAD)
commit "Fixed stuff."
if (cd "$repo" && "$checker" --range "$good") >"$work/output" 2>&1; then
    passed=$((passed + 1))
else
    failed=$((failed + 1))
    red "FAIL: range of valid commits should pass"
    sed 's/^/    /' "$work/output" >&2
fi
if (cd "$repo" && "$checker" --range "$good..HEAD") >"$work/output" 2>&1; then
    failed=$((failed + 1))
    red "FAIL: range with an invalid commit should fail"
else
    passed=$((passed + 1))
fi

step "Docs list the same types and scopes as the checker"
root="$(cd "$(dirname "$0")/.." && pwd)"
same() {
    if [[ $2 == "$3" ]]; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        red "FAIL: $1 is out of date"
        red "    checker: $3"
        red "    file:    $2"
    fi
}
types=$("$checker" --list types)
scopes=$("$checker" --list scopes)
same ".gitmessage types" "$(sed -n 's/^# Types: *//p' "$root/.gitmessage")" "$types"
same ".gitmessage scopes" "$(sed -n 's/^# Scopes: *//p' "$root/.gitmessage")" "$scopes"
# CONTRIBUTING.md tables: one "| `name` |" row per type, then per scope, in order.
# shellcheck disable=SC2016 # the backticks are Markdown, not a command
table=$(sed -n 's/^| `\([a-z0-9-]*\)` |.*/\1/p' "$root/CONTRIBUTING.md" | tr '\n' ' ')
same "CONTRIBUTING.md tables" "${table% }" "$types $scopes"
if [[ " $scopes " == *" homebrew launcher "* ]]; then
    passed=$((passed + 1))
else
    failed=$((failed + 1))
    red "FAIL: the launcher scope should come right after homebrew"
    red "    checker: $scopes"
fi

step "Result"
printf '%d passed, %d failed\n' "$passed" "$failed"
((failed == 0))
