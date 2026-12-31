#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Checks commit messages against Nifto's convention: Conventional Commits 1.0.0
# (see CONTRIBUTING.md).
#
#   type(scope)!: subject
#
# The allowed types and scopes are defined below and nowhere else: the commit-msg
# hook (.githooks/commit-msg) and CI (.github/workflows/ci.yml) both run this script.
#
# Usage:
#   scripts/check-commit-message.sh <file>            check one message file (the hook)
#   scripts/check-commit-message.sh --range <revs>... check every commit listed by
#                                                     `git rev-list <revs>...` (CI)
#   scripts/check-commit-message.sh --help            print the rules, types and scopes
#   scripts/check-commit-message.sh --list types      print the type names (or: scopes)
#
# Pure bash and standard macOS/Linux tools, compatible with the bash 3.2 that ships
# with macOS.

set -euo pipefail

# One type per line: name, then what it is for.
TYPES='
feat      a new feature for users
fix       a bug fix for users
refactor  a code change that neither fixes a bug nor adds a feature
perf      faster or lighter, same behavior
test      tests only
docs      documentation only
build     build script, Package.swift, Info.plist, signing
ci        GitHub Actions workflow and Git hooks
chore     anything else that ships nothing (tooling, housekeeping)
style     formatting only, no behavior change
revert    undo an earlier commit
'

# One scope per line: name, then what it covers. The scope is optional.
SCOPES='
homebrew     Homebrew module (Sources/Nifto/Modules/Homebrew, Sources/NiftoCore/Brew)
launcher     Launcher module (Sources/Nifto/Modules/Launcher, Sources/NiftoCore/Launcher)
window-layout Window Layout module (Sources/Nifto/Modules/WindowLayout, Sources/NiftoCore/WindowLayout)
screenshot   Screenshot module (Sources/Nifto/Modules/Screenshot, Sources/NiftoCore/Screenshot)
volume       Sound module (Sources/Nifto/Modules/Volume, Sources/NiftoCore/Volume)
core         NiftoCore: logic without UI (command runner, permissions model)
app          app lifecycle, menu bar, windows, module registry (Nifto/App, Nifto/Modules)
ui           shared views and visual design (Sources/Nifto/Views)
settings     settings window and stored preferences
permissions  permission checks and the permissions panel (Sources/Nifto/Permissions)
l10n         translations (Resources/*.lproj)
build        build.sh, Package.swift, Info.plist, signing
ci           CI workflow, Git hooks, repository scripts
deps         dependencies and tool versions
docs         README, CHANGELOG and other docs
'

MAX_HEADER=72

# First words that are not in the imperative mood ("added" instead of "add").
NOT_IMPERATIVE='added adds fixed fixes updated updates removed removes changed changes
improved improves renamed renames refactored refactors moved moves deleted deletes
created creates bumped bumps implemented implements'

red() { printf '\033[31m%s\033[0m\n' "$*" >&2; }

# Names of a TYPES or SCOPES list, space separated.
names() { printf '%s\n' "$1" | awk 'NF { printf "%s%s", sep, $1; sep = " " }'; }

# in_list <word> <space separated words>
in_list() { [[ " $2 " == *" $1 "* ]]; }

usage() {
    cat <<EOF
Commit message format (Conventional Commits 1.0.0):

  type(scope): subject

  optional body, after one blank line

  optional footers, e.g. "Refs: #12" or "BREAKING CHANGE: what breaks"

- scope is optional; "!" before ":" marks a breaking change: feat(homebrew)!: ...
- subject: English, imperative mood ("add", not "added"), lowercase first letter,
  no trailing period. The whole first line is at most $MAX_HEADER characters.
- Messages written by git itself pass: "Merge ...", 'Revert "..."',
  "fixup! ...", "squash! ...", "amend! ...".

Example: feat(homebrew): show the size of each installed package

Types:
$(printf '%s\n' "$TYPES" | awk 'NF { print "  " $0 }')

Scopes (optional):
$(printf '%s\n' "$SCOPES" | awk 'NF { print "  " $0 }')
EOF
}

short_help() {
    red "Expected: type(scope): subject   (scope optional, ! before : for a breaking change)"
    red "Example:  feat(homebrew): show the size of each installed package"
    red "Types:    $(names "$TYPES")"
    red "Scopes:   $(names "$SCOPES")"
    red "Full rules: scripts/check-commit-message.sh --help, or CONTRIBUTING.md."
}

# The message as git stores it: everything from the scissors line on is dropped
# (git commit --verbose), so are comment lines, then leading blank lines.
clean_message() {
    awk '/^# -+ >8 -+$/ { exit } /^#/ { next } { print }' "$1" | awk 'NF { found = 1 } found'
}

# check_message <file> <label>: prints the problems and returns 1 when there are any.
check_message() {
    local file=$1 label=$2 message header second
    local -a errors=()

    message=$(clean_message "$file")
    header=$(printf '%s\n' "$message" | sed -n 1p | sed 's/[[:space:]]*$//')
    second=$(printf '%s\n' "$message" | sed -n 2p)

    if [[ -z $header ]]; then
        errors+=("the message is empty")
    else
        case $header in
            "Merge "* | 'Revert "'* | "fixup! "* | "squash! "* | "amend! "*) return 0 ;;
        esac

        if ((${#header} > MAX_HEADER)); then
            errors+=("the first line is ${#header} characters long, the maximum is $MAX_HEADER")
        fi
        if printf '%s' "$header" | LC_ALL=C grep -q '[^ -~]'; then
            errors+=("the first line must be plain ASCII (write it in English, no accents or emoji)")
        fi

        local pattern='^([a-z]+)(\(([^()]*)\))?(!)?: (.*)$'
        if [[ $header =~ $pattern ]]; then
            local type=${BASH_REMATCH[1]} has_scope=${BASH_REMATCH[2]} scope=${BASH_REMATCH[3]}
            local subject=${BASH_REMATCH[5]}

            if ! in_list "$type" "$(names "$TYPES")"; then
                errors+=("unknown type \"$type\", use one of: $(names "$TYPES")")
            fi
            if [[ -n $has_scope ]] && ! in_list "$scope" "$(names "$SCOPES")"; then
                errors+=("unknown scope \"$scope\", use one of: $(names "$SCOPES") (or no scope)")
            fi

            if [[ -z $subject ]]; then
                errors+=("the subject after \": \" is empty")
            elif [[ $subject == [[:space:]]* ]]; then
                errors+=("put exactly one space after \":\"")
            else
                if [[ $subject == [[:upper:]]* ]]; then
                    errors+=("start the subject with a lowercase letter")
                fi
                if [[ $subject == *. ]]; then
                    errors+=("remove the period at the end of the subject")
                fi
                local first=${subject%% *}
                if in_list "$first" "$(printf '%s' "$NOT_IMPERATIVE" | tr '\n' ' ')"; then
                    errors+=("use the imperative mood: \"add\", not \"added\" or \"adds\" (subject starts with \"$first\")")
                fi
            fi
        else
            errors+=("the first line must look like \"type(scope): subject\" or \"type: subject\"")
        fi

        if [[ -n $second ]]; then
            errors+=("leave the second line blank, between the first line and the body")
        fi
    fi

    if ((${#errors[@]} > 0)); then
        red "$label does not follow the convention:"
        red "  > $header"
        local error
        for error in "${errors[@]}"; do
            red "  - $error"
        done
        return 1
    fi
}

check_range() {
    local shas sha tmp checked=0 failed=0
    if ! shas=$(git rev-list "$@"); then
        red "Cannot list commits for: $*"
        exit 2
    fi
    tmp=$(mktemp)
    # shellcheck disable=SC2064 # expand now: $tmp is local to this function.
    trap "rm -f '$tmp'" EXIT
    for sha in $shas; do
        git log -1 --format=%B "$sha" >"$tmp"
        checked=$((checked + 1))
        if ! check_message "$tmp" "Commit $(git rev-parse --short "$sha")"; then
            failed=$((failed + 1))
        fi
    done
    if ((failed > 0)); then
        red ""
        short_help
        red "$failed of $checked commit message(s) do not follow the convention."
        red "Fix them with git rebase -i (reword), then push again."
        exit 1
    fi
    printf 'All %d commit message(s) follow the convention.\n' "$checked"
}

case ${1:-} in
    -h | --help)
        usage
        ;;
    --list)
        case ${2:-} in
            types) names "$TYPES" ;;
            scopes) names "$SCOPES" ;;
            *)
                red "Usage: $0 --list types|scopes"
                exit 2
                ;;
        esac
        echo
        ;;
    --range)
        shift
        if (($# == 0)); then
            red "Usage: $0 --range <revs>..."
            exit 2
        fi
        check_range "$@"
        ;;
    '' | -*)
        red "Usage: $0 <message file> | --range <revs>... | --list types|scopes | --help"
        exit 2
        ;;
    *)
        if [[ ! -r $1 ]]; then
            red "Cannot read $1"
            exit 2
        fi
        if ! check_message "$1" "This commit message"; then
            red ""
            short_help
            exit 1
        fi
        ;;
esac
